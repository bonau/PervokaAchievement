require File.expand_path('../../spec_helper', __FILE__)
require 'securerandom'

RSpec.describe PervokaAchievement::BuiltinRules, type: :job do
  fixtures :users, :email_addresses

  let(:actor) { User.find(2) }
  let(:other) { User.find(1) }
  before do
    allow(Mailer).to receive(:achievement_unlocked).and_return(double(deliver_later: nil))
  end

  def packet(facts = {}, version: 4)
    envelope = { 'actor_id' => actor.id, 'subject_id' => 1, 'occurred_at' => Time.current.iso8601(6) }
    envelope.merge!('schema_version' => version, 'event_id' => SecureRandom.uuid) if version
    envelope.merge(facts)
  end

  def run_event(event, facts, version: 4)
    PervokaAchievement::DomainEventJob.perform_now(event, packet(facts, version: version))
  end

  # An independent oracle of the pre-v1.3 identities and event semantics.
  # Both the legacy snapshots and newer raw snapshots must award the same types.
  CASES = [
    ['journal.created', { 'notes_present' => true, 'notes_length' => 200 }, %w[FirstCommentAchievement DetailedReporterAchievement]],
    ['journal.created', { 'notes_present' => true, 'notes_length' => 199 }, %w[FirstCommentAchievement]],
    ['journal.created', { 'notes_present' => false, 'notes_length' => 0 }, []],
    ['attachment.saved', { 'image_in_project' => true, 'paperwork_eligible' => false }, %w[AttachAPictureAchievement]],
    ['attachment.saved', { 'image_in_project' => false, 'paperwork_eligible' => true }, %w[PaperworkAchievement]],
    ['attachment.saved', { 'image_in_project' => false, 'paperwork_eligible' => false }, []],
    ['time_entry.created', {}, %w[TimeTrackerAchievement]],
    ['wiki.updated', {}, %w[WikiEditorAchievement]],
    ['issue.assigned', { 'first_love' => true }, %w[FirstLoveAchievement]],
    ['issue.assigned', { 'first_love' => false }, %w[FirstLoveAchievement]],
    ['issue.self_assigned', {}, %w[SelfAssignedAchievement]],
    ['issue.created', { 'first_issue' => true, 'bug' => true, 'multi_tracker' => true,
                        'tracker_name_normalized' => 'bug', 'distinct_trackers_by_author' => 3 },
     %w[CreateFirstIssueAchievement BugHunterAchievement MultiTrackerAchievement]],
    ['issue.created', { 'first_issue' => true, 'bug' => false, 'multi_tracker' => false,
                        'tracker_name_normalized' => 'feature', 'distinct_trackers_by_author' => 2 },
     %w[CreateFirstIssueAchievement]],
    ['issue.closed', { 'speed_runner' => true, 'early_bird' => true, 'long_haul' => false, 'priority_expert' => true,
                       'hours_since_created' => 23.999, 'days_until_due' => 0, 'priority_position' => 4 },
     %w[ResolveFirstIssueAchievement SpeedRunnerAchievement EarlyBirdAchievement PriorityExpertAchievement]],
    ['issue.closed', { 'speed_runner' => false, 'early_bird' => false, 'long_haul' => false, 'priority_expert' => false,
                       'hours_since_created' => 24, 'days_until_due' => -1, 'priority_position' => 2 },
     %w[ResolveFirstIssueAchievement]],
    ['issue.closed', { 'speed_runner' => false, 'early_bird' => false, 'long_haul' => false, 'priority_expert' => false,
                       'hours_since_created' => 719.999, 'days_until_due' => nil, 'priority_position' => nil },
     %w[ResolveFirstIssueAchievement]],
    ['issue.closed', { 'speed_runner' => false, 'early_bird' => false, 'long_haul' => true, 'priority_expert' => false,
                       'hours_since_created' => 720, 'days_until_due' => nil, 'priority_position' => nil },
     %w[ResolveFirstIssueAchievement LongHaulAchievement]],
    ['issue.saved', { 'night_owl' => true, 'weekend_warrior' => false, 'local_hour' => 22, 'local_weekday' => 1 },
     %w[NightOwlAchievement]],
    ['issue.saved', { 'night_owl' => false, 'weekend_warrior' => true, 'local_hour' => 5, 'local_weekday' => 6 },
     %w[WeekendWarriorAchievement]],
    ['issue.saved', { 'night_owl' => true, 'weekend_warrior' => true, 'local_hour' => 4, 'local_weekday' => 0 },
     %w[NightOwlAchievement WeekendWarriorAchievement]],
    ['issue.saved', { 'night_owl' => false, 'weekend_warrior' => false, 'local_hour' => 21, 'local_weekday' => 5 }, []],
    ['project.closed', {}, %w[CloseProjectAchievement]],
    ['project.reopened', {}, %w[ItMustBeKiddingAchievement]],
    ['member.created', { 'team_player' => true, 'active_memberships' => 3 }, %w[TeamPlayerAchievement]],
    ['member.created', { 'team_player' => false, 'active_memberships' => 2 }, []]
  ].freeze

  it 'has one immutable seed and matching old identity for every builtin' do
    expect(described_class::SEEDS.map(&:legacy_type)).to match_array(CASES.flat_map(&:last).uniq)
    expect(described_class::SEEDS.size).to eq(21)
    expect(described_class::SEEDS).to be_frozen
    expect(described_class::SEEDS.all? { |seed| seed.frozen? && seed.condition_json.frozen? }).to be(true)
    expect(described_class::SEEDS.all? { |seed| seed.key.start_with?('builtin:') }).to be(true)
    expect(described_class.for_type('CustomRule:1')).to be_nil
  end

  CASES.each_with_index do |(event, facts, expected), index|
    [nil, 2, 3, 4, 5].each do |version|
      it "matches case #{index + 1} (#{event}, packet #{version || '1.1'})" do
        # v1.1 jobs do not have raw fields introduced in v1.2/1.3.
        captured = if version.nil?
                     facts.except('tracker_name_normalized', 'distinct_trackers_by_author', 'hours_since_created',
                                  'days_until_due', 'priority_position', 'local_hour', 'local_weekday', 'active_memberships')
                   else
                     facts
                   end
        User.current = other
        event_packet = packet(captured, version: version)
        2.times { PervokaAchievement::DomainEventJob.perform_now(event, event_packet) }
        expect(actor.achievements.pluck(:type)).to match_array([4, 5].include?(version) ? expected : expected - ['PriorityExpertAchievement'])
        expect(other.achievements).to be_empty
      ensure
        User.current = nil
      end
    end
  end

  it 'evaluates current raw fields, not the backward-compatible boolean flags' do
    run_event('issue.closed', { 'hours_since_created' => 24, 'days_until_due' => -1, 'priority_position' => 2,
                               'speed_runner' => true, 'early_bird' => true, 'priority_expert' => false, 'long_haul' => true })
    expect(actor.achievements.pluck(:type)).to eq(['ResolveFirstIssueAchievement'])
  end

  it 'only evaluates legacy packets with absent envelope, not broken or unknown envelopes' do
    invalid_packets = [
      packet({}, version: 999),
      packet.except('event_id'),
      packet.except('schema_version'),
      packet.merge('event_id' => 'invalid'),
      packet.merge('occurred_at' => 'invalid')
    ]
    invalid_packets.each { |facts| PervokaAchievement::DomainEventJob.perform_now('issue.closed', facts) }
    expect(actor.achievements).to be_empty
  end

  it 'preserves the old award id, dates, settings, progress, score and callbacks across queued packet versions' do
    timestamp = 2.days.ago.change(usec: 0)
    old_award = ResolveFirstIssueAchievement.create!(user: actor, created_at: timestamp, notified_at: timestamp)
    AchievementSetting.create!(achievement_type: 'ResolveFirstIssueAchievement', custom_title: 'Legacy title', custom_points: 42)
    progress = AchievementProgress.create!(user: actor, achievement_type: 'ResolveFirstIssueAchievement', current_count: 3)
    custom = CustomAchievementRule.create!(title: 'New rule', description: 'New rule text', enabled: true,
      event_name: 'issue.closed', condition_json: '{"always":true}', target_count: 2)
    legacy = packet({ 'speed_runner' => false, 'early_bird' => false, 'long_haul' => false, 'priority_expert' => false }, version: nil)
    PervokaAchievement::DomainEventJob.perform_now('issue.closed', legacy)
    expect(custom.custom_achievement_receipts.count).to eq(0)
    modern = packet({ 'hours_since_created' => 24, 'days_until_due' => -1, 'priority_position' => 2 })
    2.times { PervokaAchievement::DomainEventJob.perform_now('issue.closed', modern) }
    expect(custom.custom_achievement_receipts.count).to eq(1)
    expect(actor.achievements.pluck(:id)).to eq([old_award.id])
    expect(old_award.reload.created_at).to eq(timestamp)
    expect(old_award.notified_at).to eq(timestamp)
    expect(old_award.definition).to eq(ResolveFirstIssueAchievement)
    expect(Achievement.text_for(old_award, :title)).to eq('Legacy title')
    expect(actor.achievement_score).to eq(42)
    expect(progress.reload.current_count).to eq(3)
  end

  it 'awards a missing legacy identity in the same way once, alongside a v1.2 custom rule' do
    AchievementSetting.create!(achievement_type: 'ResolveFirstIssueAchievement', custom_points: 42)
    custom = CustomAchievementRule.create!(title: 'Rule', description: 'Rule text', enabled: true,
      event_name: 'issue.closed', condition_json: '{"always":true}')
    payloads = []
    PervokaAchievement::Api.on(:achievement_unlocked) { |p| payloads << p }
    run_event('issue.closed', { 'speed_runner' => false, 'early_bird' => false, 'long_haul' => false, 'priority_expert' => false }, version: nil)
    expect(custom.achievements.count).to eq(0)
    legacy_award = actor.achievements.find_by!(type: 'ResolveFirstIssueAchievement')
    run_event('issue.closed', { 'speed_runner' => false, 'early_bird' => false, 'long_haul' => false, 'priority_expert' => false }, version: 2)
    run_event('issue.closed', { 'hours_since_created' => 25, 'days_until_due' => -1, 'priority_position' => 3 })
    expect(actor.achievements.where(type: 'ResolveFirstIssueAchievement').pluck(:id)).to eq([legacy_award.id])
    expect(custom.achievements.count).to eq(1)
    expect(payloads.count { |p| p[:achievement_class] == ResolveFirstIssueAchievement }).to eq(1)
    expect(actor.achievement_score).to eq(42 + custom.points)
  ensure
    PervokaAchievement::Api.reset!
  end

  it 'backfills missing milestone awards on a later qualifying event without relaxing custom first-event rules' do
    [
      ['issue.created', 'first_issue', CreateFirstIssueAchievement],
      ['issue.assigned', 'first_love', FirstLoveAchievement]
    ].each do |event, flag, klass|
      setting = AchievementSetting.create!(achievement_type: klass.name, enabled: false)
      first_rule = CustomAchievementRule.create!(title: "First #{event}", description: 'Strict first',
        event_name: event, condition_json: { field: flag, op: 'eq', value: true }.to_json, enabled: true)
      later_rule = CustomAchievementRule.create!(title: "Later #{event}", description: 'Known later',
        event_name: event, condition_json: { field: flag, op: 'eq', value: false }.to_json, enabled: true)
      run_event(event, { flag => true })
      expect(actor.awarded?(klass)).to be(false)
      expect(first_rule.achievements.count).to eq(1)
      expect(later_rule.achievements.count).to eq(0)
      setting.update!(enabled: true)
      run_event(event, { flag => nil })
      expect(actor.awarded?(klass)).to be(true)
      expect(later_rule.achievements.count).to eq(0)
      2.times { run_event(event, { flag => false }) }
      expect(actor.achievements.where(type: klass.name).count).to eq(1)
      expect(first_rule.achievements.count).to eq(1)
      expect(later_rule.achievements.count).to eq(1)
    end
  end

  it 'finalizes schema-five candidates in the worker without reinterpreting schema-four facts' do
    rule = CustomAchievementRule.create!(title: 'Only first', description: 'Synthetic', enabled: true,
      event_name: 'issue.created', condition_json: { field: 'first_issue', op: 'eq', value: true }.to_json)
    t = Time.current + 1.second
    later = packet({ 'first_issue' => false }, version: 5).merge('occurred_at' => (t + 1.second).iso8601(6))
    first = packet({ 'first_issue' => true }, version: 5).merge('occurred_at' => t.iso8601(6))
    job = PervokaAchievement::DomainEventJob
    job.perform_now('issue.created', later)
    expect(rule.achievements.count).to eq(0)
    2.times { job.perform_now('issue.created', first) }
    expect(rule.achievements.count).to eq(1)
    expect(FirstAchievementOccurrence.find_by!(user_id: actor.id, event_kind: 'issue.created').claimed_event_id).to eq(first['event_id'])
    old = packet({ 'first_love' => true }, version: 4)
    job.perform_now('issue.assigned', old)
    expect(FirstAchievementOccurrence.where(user_id: actor.id, event_kind: 'issue.assigned')).to be_empty
  end

  it 'awards missing milestones to existing users even when the strict flags are false' do
    run_event('issue.created', { 'first_issue' => false })
    run_event('issue.assigned', { 'first_love' => false })
    expect(actor.awarded?(CreateFirstIssueAchievement)).to be(true)
    expect(actor.awarded?(FirstLoveAchievement)).to be(true)
  end

  it 'honors legacy settings and serializes the explicit 1.x award entry point with queued awards' do
    setting = AchievementSetting.create!(achievement_type: 'FirstCommentAchievement', enabled: false)
    run_event('journal.created', { 'notes_present' => true, 'notes_length' => 20 })
    expect(actor.awarded?(FirstCommentAchievement)).to be(false)
    setting.update!(enabled: true)
    FirstCommentAchievement.check_comment(actor, notes_present: true)
    run_event('journal.created', { 'notes_present' => true, 'notes_length' => 20 })
    actor.award(FirstCommentAchievement)
    expect(actor.achievements.where(type: 'FirstCommentAchievement').count).to eq(1)
  end
end
