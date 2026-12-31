require File.expand_path('../../spec_helper', __FILE__)
require 'securerandom'

RSpec.describe PervokaAchievement::DomainEventJob, type: :job do
  fixtures :users, :email_addresses
  let(:actor) { User.find(2) }
  let(:other) { User.find(1) }
  let(:attributes) do
    { title: 'Synthetic custom', description: 'Rule test', points: 35, enabled: true,
      event_name: 'journal.created', condition_json: '{"field":"notes_length","op":"gte","value":20}' }
  end
  before { allow(Mailer).to receive(:achievement_unlocked).and_return(double(deliver_later: nil)) }

  def facts(extra = {})
    { 'actor_id' => actor.id, 'subject_id' => 1, 'schema_version' => 2,
      'event_id' => SecureRandom.uuid, 'occurred_at' => Time.current.iso8601(6),
      'notes_present' => true, 'notes_length' => 25 }.merge(extra)
  end

  def run_event(packet)
    described_class.perform_now('journal.created', packet)
  end

  it 'awards stable distinct custom rules on matching committed events, once each, alongside legacy awards' do
    first = CustomAchievementRule.create!(attributes)
    second = CustomAchievementRule.create!(attributes.merge(title: 'Another', points: 15))
    User.current = other
    packet = facts
    2.times { run_event(packet) }
    expect(actor.achievements.where(custom_achievement_rule_id: [first.id, second.id]).count).to eq(2)
    expect(actor.awarded?(first)).to be(true)
    expect(actor.awarded?('FirstCommentAchievement')).to be(true)
    expect(other.awarded?(first)).to be(false)
    expect(actor.achievement_score).to eq(Achievement.definition_for_type('FirstCommentAchievement').points + 50)
  ensure
    User.current = nil
  end

  it 'uses progress receipts for distinct event IDs and bounds receipts at the target count' do
    rule = CustomAchievementRule.create!(attributes.merge(target_count: 2))
    packet = facts
    2.times { run_event(packet) }
    expect(rule.custom_achievement_receipts.count).to eq(1)
    expect(actor.awarded?(rule)).to be(false)
    expect(CustomAchievementReceipt.progresses_for(actor, [rule])[rule.name].percentage).to eq(50)
    run_event(facts('notes_length' => 5))
    expect(rule.custom_achievement_receipts.count).to eq(1)
    2.times { run_event(facts) }
    expect(rule.custom_achievement_receipts.count).to eq(2)
    expect(rule.achievements.count).to eq(1)
  end

  it 'keeps identity, progress and one award when the administrator renames a rule' do
    rule = CustomAchievementRule.create!(attributes.merge(target_count: 2))
    key = rule.name
    first = facts
    run_event(first)
    rule.update!(title: 'Renamed in progress')
    expect(rule.reload.name).to eq(key)
    expect(CustomAchievementReceipt.progresses_for(actor, [rule])[key].current_count).to eq(1)
    run_event(first)
    expect(rule.custom_achievement_receipts.count).to eq(1)
    run_event(facts)
    award_id = rule.achievements.first.id
    rule.update!(title: 'Renamed after award')
    run_event(facts)
    expect(rule.achievements.pluck(:id)).to eq([award_id])
    expect(Achievement.find(award_id).definition.name).to eq(key)
    expect(Achievement.text_for(Achievement.find(award_id), :title)).to eq('Renamed after award')
  end

  it 'does not evaluate pre-enable, disabled, re-enabled-old or v1.1 packets but preserves existing progress' do
    old = facts
    rule = CustomAchievementRule.create!(attributes.merge(target_count: 2))
    run_event(old.merge('occurred_at' => (rule.enabled_at - 1.second).iso8601(6)))
    run_event(facts.except('event_id', 'schema_version'))
    expect(rule.custom_achievement_receipts.count).to eq(0)
    packet = facts
    run_event(packet)
    queued = facts
    rule.update!(enabled: false)
    run_event(queued)
    expect(rule.custom_achievement_receipts.count).to eq(1)
    rule.update!(enabled: true)
    run_event(queued.merge('occurred_at' => (rule.enabled_at - 1.second).iso8601(6)))
    run_event(packet)
    expect(rule.custom_achievement_receipts.count).to eq(1)
    run_event(facts)
    expect(actor.awarded?(rule)).to be(true)
    rule.update!(enabled: false)
    expect(actor.awarded?(rule)).to be(true)
  end

  it 'does not award a custom rule for an invalid persisted expression or inactive actor, and other rules still award' do
    bad = CustomAchievementRule.create!(attributes)
    bad.update_columns(condition_json: '{"not":{"field":"private_notes","op":"eq","value":"x"}}')
    good = CustomAchievementRule.create!(attributes.merge(title: 'Valid rule'))
    run_event(facts)
    expect(actor.awarded?(bad)).to be(false)
    expect(actor.awarded?(good)).to be(true)
    another = CustomAchievementRule.create!(attributes.merge(title: 'Inactive actor'))
    actor.update_columns(status: User::STATUS_LOCKED)
    run_event(facts)
    expect(actor.awarded?(another)).to be(false)
  end

  it 'does not take a rule lock for a nonmatching expression' do
    rule = CustomAchievementRule.create!(attributes)
    expect(CustomAchievementRule).not_to receive(:lock)
    run_event(facts('notes_length' => 1))
    expect(actor.awarded?(rule)).to be(false)
  end

  it 'rechecks enablement after a matching rule has been read' do
    rule = CustomAchievementRule.create!(attributes)
    allow(CustomAchievementRule).to receive(:lock).and_wrap_original do |original, *args|
      rule.update_columns(enabled: false)
      original.call(*args)
    end
    run_event(facts)
    expect(actor.awarded?(rule)).to be(false)
  end

  it 'keeps existing awards but skips all new awards and receipts for inactive actors, even with old packets' do
    historical = Achievement.create!(user: actor, type: 'FirstLoveAchievement')
    rule = CustomAchievementRule.create!(attributes.merge(target_count: 2))
    actor.update_columns(status: User::STATUS_LOCKED)
    run_event(facts)
    run_event(facts.except('event_id', 'schema_version'))
    expect(actor.achievements.pluck(:id)).to eq([historical.id])
    expect(rule.custom_achievement_receipts.count).to eq(0)
  end

  it 'continues processing the bounded first rules when excess rules already exist' do
    stub_const('PervokaAchievement::RuleCatalog::MAX_ACTIVE_PER_EVENT', 2)
    first = CustomAchievementRule.create!(attributes)
    second = CustomAchievementRule.create!(attributes)
    excess = CustomAchievementRule.create!(attributes.merge(enabled: false))
    expect(excess.update(enabled: true)).to be(false)
    excess.update_columns(enabled: true, enabled_at: Time.current, first_enabled_at: Time.current)
    run_event(facts)
    expect(actor.awarded?(first)).to be(true)
    expect(actor.awarded?(second)).to be(true)
    expect(actor.awarded?(excess)).to be(false)
    expect(actor.awarded?('FirstCommentAchievement')).to be(true)
  end

  it 'rolls back a failed receipt/award transaction, then retries without losing progress' do
    rule = CustomAchievementRule.create!(attributes.merge(target_count: 2))
    run_event(facts)
    final = facts
    allow(Achievement).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(Achievement.new))
    run_event(final)
    expect(rule.custom_achievement_receipts.count).to eq(1)
    expect(rule.achievements.count).to eq(0)
    allow(Achievement).to receive(:create!).and_call_original
    run_event(final)
    expect(rule.custom_achievement_receipts.count).to eq(2)
    expect(rule.achievements.count).to eq(1)
  end
end
