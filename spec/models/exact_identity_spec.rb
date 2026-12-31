require_relative '../spec_helper'

# MySQL compares strings without letter case and PostgreSQL does not. Both must
# read stored identities alike, also rows that only an old version or a manual
# change could have written.
RSpec.describe 'Exact identities on every database' do
  fixtures :users, :email_addresses

  let(:user) { User.find(2) }
  let(:rule) do
    CustomAchievementRule.create!(title: 'Rule', description: 'Test', event_name: 'issue.closed', condition_json: '{"always":true}')
  end

  before do
    allow(Mailer).to receive(:achievement_unlocked).and_return(double(deliver_later: nil))
    allow(Redmine::Plugin).to receive(:installed?).and_call_original
    allow(Redmine::Plugin).to receive(:installed?).with('sample_plugin').and_return(true)
    PervokaAchievement::Api.define_achievement('sample_plugin:commenter', event: 'journal.created', condition: { 'always' => true })
  end

  after { PervokaAchievement::Api.reset! }

  def store(type, **attributes)
    now = Time.current
    Achievement.insert_all!([{ user_id: user.id, type: type, created_at: now, updated_at: now }.merge(attributes)])
    Achievement.order(:id).last
  end

  def comment
    2.times do
      PervokaAchievement::DomainEventJob.perform_now('journal.created', {
        'actor_id' => user.id, 'subject_id' => 1, 'schema_version' => 5, 'event_id' => SecureRandom.uuid,
        'occurred_at' => Time.current.utc.iso8601(6), 'notes_present' => true, 'notes_length' => 5,
        'plugin_definitions' => ['sample_plugin:commenter']
      })
    end
  end

  it 'awards beside an old row that differs only in letter case, and leaves that row alone' do
    old = [store('firstcommentachievement'), store('SAMPLE_plugin:commenter')]
    before = old.map { |award| award.reload.attributes }
    types = %w[FirstCommentAchievement sample_plugin:commenter]
    expect(types.map { |type| user.awarded?(type) }).to eq([false, false])
    comment
    expect(types.map { |type| user.awarded?(type) }).to eq([true, true])
    expect(user.achievements.order(:id).pluck(:type)).to eq(%w[firstcommentachievement SAMPLE_plugin:commenter] + types)
    expect(old.map { |award| award.reload.attributes }).to eq(before)
    expect(old.map(&:definition)).to all(be_a(Achievement::ArchivedDefinition))
  end

  # A database that ignores letter case has room for one of the two rows. The
  # old one is then reported and never counted, changed or replaced.
  it 'never counts progress on a row or receipt of another letter case' do
    PervokaAchievement::Api.define_achievement('sample_plugin:counter', event: 'journal.created',
      condition: { 'always' => true }, target_count: 3)
    reasons = []
    subscriber = ActiveSupport::Notifications.subscribe('event_failed.pervoka_achievement') { |*, payload| reasons << payload[:reason] }
    ignores_case = Achievement.connection.adapter_name.match?(/mysql|trilogy/i)
    deliver = lambda do |id|
      PervokaAchievement::DomainEventJob.perform_now('journal.created', {
        'actor_id' => user.id, 'subject_id' => 1, 'schema_version' => 5, 'event_id' => id,
        'occurred_at' => Time.current.utc.iso8601(6), 'notes_present' => false, 'notes_length' => 0,
        'plugin_definitions' => ['sample_plugin:counter']
      })
    end
    counts = -> { AchievementProgress.where(user_id: user.id).pluck(:achievement_type, :current_count).sort }

    id = SecureRandom.uuid
    receipt = AchievementEventReceipt.create!(user_id: user.id, achievement_type: 'SAMPLE_plugin:counter', event_id: id)
    deliver.call(id)
    expect(counts.call).to eq(ignores_case ? [] : [['sample_plugin:counter', 1]])
    receipt.destroy!
    AchievementProgress.where(user_id: user.id).delete_all

    AchievementProgress.create!(user: user, achievement_type: 'SAMPLE_plugin:counter', current_count: 2)
    receipts = AchievementEventReceipt.where(user_id: user.id).count
    deliver.call(SecureRandom.uuid)
    expected = [['SAMPLE_plugin:counter', 2]] + (ignores_case ? [] : [['sample_plugin:counter', 1]])
    expect(counts.call).to eq(expected)
    expect(AchievementEventReceipt.where(user_id: user.id).count).to eq(receipts + (ignores_case ? 0 : 1))
    expect(user.awarded?('sample_plugin:counter')).to be(false)
    expect(reasons).to eq(ignores_case ? %w[identity_conflict identity_conflict] : [])
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  it 'adds up the leaderboard exactly like the profiles, for every kind of identity' do
    now = Time.current
    AchievementSetting.create!(achievement_type: 'firstloveachievement', custom_points: 77)
    AchievementSetting.create!(achievement_type: 'GoneAchievement', custom_points: 5)
    types = ['FirstLoveAchievement', 'firstloveachievement', 'GoneAchievement', 'NeverKnownAchievement',
             'sample_plugin:commenter', nil, 'FirstLoveAchievement']
    Achievement.insert_all!(types.map { |type| { user_id: user.id, type: type, custom_achievement_rule_id: nil, created_at: now, updated_at: now } })
    store('FirstCommentAchievement', custom_achievement_rule_id: rule.id)
    cache = AchievementSetting.all.index_by(&:achievement_type)
    expect(Achievement.totals_for([user.id, 1], cache)).to eq(user.id => [user.achievement_score, types.size + 1])
    expect(Achievement.totals_for([], cache)).to eq({})
  end

  it 'reads a row with a custom rule as an award of that rule only, whatever its type' do
    award = store('FirstCommentAchievement', custom_achievement_rule_id: rule.id)
    expect(award.definition).to eq(rule)
    expect([user.awarded?(rule), user.awarded?('FirstCommentAchievement')]).to eq([true, false])
    comment
    expect(user.awarded?('FirstCommentAchievement')).to be(true)
    expect(user.achievements.where(custom_achievement_rule_id: rule.id).count).to eq(1)
    expect(award.reload.type).to eq('FirstCommentAchievement')
  end

  it 'applies a setting to exactly its type, one by one and in the total' do
    AchievementSetting.create!(achievement_type: 'firstloveachievement', enabled: false, custom_points: 77, custom_title: 'Odd')
    awards = [store('FirstLoveAchievement'), store('firstloveachievement')]
    expect(awards.map { |award| award.definition.effective_points }).to eq([10, 77])
    expect(user.achievement_score).to eq(87)
    cache = AchievementSetting.all.index_by(&:achievement_type)
    [nil, cache].each { |settings| expect(Achievement.text_for(awards.last, :title, settings)).to eq('Odd') }
    [nil, cache].each { |settings| expect(Achievement.text_for(awards.first, :title, settings)).to eq(I18n.t('achievement.first_love_achievement.title')) }
    expect(AchievementSetting.enabled?(awards.first.definition)).to be(true)
    expect(AchievementSetting.for(awards.first.definition)).to be_new_record
  end
end
