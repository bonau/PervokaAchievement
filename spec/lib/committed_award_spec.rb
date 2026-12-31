require_relative '../spec_helper'
require 'timeout'

RSpec.describe 'Committed award lifecycle', type: :model do
  # Real commits and independently pooled connections are required here.
  self.use_transactional_tests = false

  before do
    @actor = User.create!(login: "pervoka-commit-#{SecureRandom.hex(8)}", firstname: 'Synthetic', lastname: 'Actor',
                          mail: "#{SecureRandom.hex(8)}@example.test", status: User::STATUS_ACTIVE)
    allow(Mailer).to receive(:achievement_unlocked).and_return(double(deliver_later: nil))
  end

  after do
    if @actor
      Achievement.where(user_id: @actor.id).delete_all
      AchievementProgress.where(user_id: @actor.id).delete_all
      FirstAchievementOccurrence.where(user_id: @actor.id).delete_all
      CustomAchievementReceipt.where(user_id: @actor.id).delete_all
      @actor.destroy!
    end
    @rule&.destroy!
    PervokaAchievement::Api.reset!
  end

  def parallel(count = 4, &block)
    workers = count.times.map do |index|
      Thread.new { ActiveRecord::Base.connection_pool.with_connection { block.call(index) } }
    end
    Timeout.timeout(45) { workers.map(&:value) }
  ensure
    workers&.each { |worker| worker.join(5) }
  end

  it 'publishes only after outer commit, with other connections seeing the record' do
    api = PervokaAchievement::Api
    @rule = CustomAchievementRule.create!(title: 'Commit fixture', description: 'Test', enabled: true,
      event_name: 'issue.created', condition_json: '{"always":true}')
    payloads = []
    FirstAchievementOccurrence.create!(user_id: @actor.id, event_kind: 'synthetic.fixture', token: SecureRandom.uuid)
    api.on(:achievement_unlocked) do
      # A legitimate fixture write violates its uniqueness constraint. The
      # already committed award and independent subscribers must survive.
      FirstAchievementOccurrence.create!(user_id: @actor.id, event_kind: 'synthetic.fixture', token: SecureRandom.uuid)
    end
    api.on(:achievement_unlocked) do |payload|
      record_id = payload.fetch(:achievement).id
      visible = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection { Achievement.exists?(id: record_id) }
      end.value
      payloads << [record_id, visible]
    end
    Achievement.transaction do
      Achievement.transaction(requires_new: true) { Achievement.create!(type: 'FirstLoveAchievement', user: @actor) }
      Achievement.create!(type: 'CloseProjectAchievement', user: @actor)
      Achievement.create!(user: @actor, custom_achievement_rule: @rule)
      expect(payloads).to be_empty
    end
    expect(payloads.size).to eq(3)
    expect(payloads.all? { |_, visible| visible }).to be(true)
    expect(@actor.achievements.count).to eq(3)
    expect(Mailer).to have_received(:achievement_unlocked).exactly(3).times
    Achievement.transaction do
      Achievement.transaction(requires_new: true) { Achievement.create!(type: 'FirstCommentAchievement', user: @actor) }
      raise ActiveRecord::Rollback
    end
    expect(payloads.size).to eq(3)
    expect(@actor.achievements.where(type: 'FirstCommentAchievement')).to be_empty
  end

  # Rails runs commit callbacks of a nested transaction early in such a case.
  it 'sends mail and the unlocked event once, only when a transaction that is not joinable commits' do
    unlocked = []
    PervokaAchievement::Api.on(:achievement_unlocked) do |payload|
      unlocked << [payload.fetch(:achievement).type, Achievement.connection.transaction_open?]
    end
    award = lambda do |outcome|
      Achievement.transaction(joinable: false) do
        Achievement.create!(type: 'FirstLoveAchievement', user: @actor)
        Achievement.transaction { Achievement.create!(type: 'CloseProjectAchievement', user: @actor) }
        Achievement.transaction do
          Achievement.create!(type: 'FirstCommentAchievement', user: @actor)
          raise ActiveRecord::Rollback
        end
        expect(unlocked).to be_empty
        expect(Mailer).not_to have_received(:achievement_unlocked)
        raise ActiveRecord::Rollback if outcome == :rollback
      end
    end
    award.call(:rollback)
    expect(unlocked).to be_empty
    expect(Mailer).not_to have_received(:achievement_unlocked)
    expect(@actor.achievements.reload).to be_empty
    award.call(:commit)
    expect(unlocked).to match_array([['FirstLoveAchievement', false], ['CloseProjectAchievement', false]])
    expect(Mailer).to have_received(:achievement_unlocked).twice
    expect(@actor.achievements.reload.pluck(:type)).to match_array(%w[FirstLoveAchievement CloseProjectAchievement])
  end

  it 'retries transient evaluation failures instead of silently losing the event' do
    packet = { 'actor_id' => @actor.id, 'notes_present' => true, 'notes_length' => 200 }
    previous = PervokaAchievement::DomainEventJob.queue_adapter
    adapter = ActiveJob::QueueAdapters::TestAdapter.new
    PervokaAchievement::DomainEventJob.queue_adapter = adapter
    failure = ActiveRecord::Deadlocked.new('synthetic transient error')
    allow(PervokaAchievement::BuiltinRules).to receive(:award).and_wrap_original do |method, seed, actor|
      raise failure if seed.type == 'DetailedReporterAchievement'
      method.call(seed, actor)
    end
    PervokaAchievement::DomainEventJob.perform_now('journal.created', packet)
    expect(adapter.enqueued_jobs.size).to eq(1)
    retry_job = adapter.enqueued_jobs.first
    expect(retry_job[:job]).to eq(PervokaAchievement::DomainEventJob)
    expect(@actor.achievements).to be_empty
    allow(PervokaAchievement::BuiltinRules).to receive(:award).and_call_original
    ActiveJob::Base.execute(retry_job)
    PervokaAchievement::DomainEventJob.perform_now('journal.created', packet)
    expect(@actor.achievements.where(type: 'FirstCommentAchievement').count).to eq(1)
  ensure
    PervokaAchievement::DomainEventJob.queue_adapter = previous
  end

  PervokaAchievement::TransientErrors::CLASSES.each do |error_class|
    it "retries #{error_class} after the complete actor transaction rolls back" do
      previous = PervokaAchievement::DomainEventJob.queue_adapter
      adapter = ActiveJob::QueueAdapters::TestAdapter.new
      PervokaAchievement::DomainEventJob.queue_adapter = adapter
      packet = { 'actor_id' => @actor.id, 'notes_present' => true, 'notes_length' => 200 }
      allow(PervokaAchievement::BuiltinRules).to receive(:award).and_wrap_original do |method, seed, actor|
        raise error_class, 'synthetic transient error' if seed.type == 'DetailedReporterAchievement'
        method.call(seed, actor)
      end
      PervokaAchievement::DomainEventJob.perform_now('journal.created', packet)
      expect(adapter.enqueued_jobs.size).to eq(1)
      expect(@actor.achievements).to be_empty
      allow(PervokaAchievement::BuiltinRules).to receive(:award).and_call_original
      ActiveJob::Base.execute(adapter.enqueued_jobs.first)
      expect(@actor.achievements.where(type: 'FirstCommentAchievement').count).to eq(1)
    ensure
      PervokaAchievement::DomainEventJob.queue_adapter = previous
    end
  end

  it 'does not raise into the committed request when a real inline adapter cannot delay a retry' do
    previous = PervokaAchievement::DomainEventJob.queue_adapter
    PervokaAchievement::DomainEventJob.queue_adapter = ActiveJob::QueueAdapters::InlineAdapter.new
    allow(PervokaAchievement::BuiltinRules).to receive(:award).and_raise(ActiveRecord::Deadlocked.new('synthetic transient error'))
    packet = { 'actor_id' => @actor.id, 'notes_present' => true, 'notes_length' => 200 }
    participant = PervokaAchievement::CommittedEvent.new('journal.created', packet)
    expect do
      User.transaction do
        @actor.update!(firstname: 'Committed')
        User.connection.add_transaction_record(participant)
      end
    end.not_to raise_error
    expect(@actor.reload.firstname).to eq('Committed')
    expect(@actor.achievements).to be_empty
  ensure
    PervokaAchievement::DomainEventJob.queue_adapter = previous
  end

  it 'serializes independent deliveries of awards and progress' do
    api = PervokaAchievement::Api
    allow(Redmine::Plugin).to receive(:installed?).and_call_original
    allow(Redmine::Plugin).to receive(:installed?).with('sample_plugin').and_return(true)
    api.define_achievement('sample_plugin:progress', event: 'wiki.updated', condition: { 'always' => true }, target_count: 80)
    packets = Array.new(80) do
      { 'actor_id' => @actor.id, 'subject_id' => 1, 'occurred_at' => Time.current.utc.iso8601(6), 'schema_version' => 5,
        'event_id' => SecureRandom.uuid, 'plugin_definitions' => ['sample_plugin:progress'] }
    end
    parallel do |index|
      packets.each_slice(20).to_a.fetch(index).each { |packet| PervokaAchievement::DomainEventJob.perform_now('wiki.updated', packet) }
    end
    expect(@actor.achievements.where(type: 'WikiEditorAchievement').count).to eq(1)
    expect(@actor.achievements.where(type: 'sample_plugin:progress').count).to eq(1)
    expect(AchievementProgress.find_by!(user_id: @actor.id, achievement_type: 'sample_plugin:progress').current_count).to eq(80)
    expect(@actor.reload.status).to eq(User::STATUS_ACTIVE)
  ensure
    AchievementEventReceipt.where(user_id: @actor.id).delete_all
  end

  it 'atomically claims and acknowledges a committed notification across real connections' do
    awards = %w[FirstLoveAchievement CreateFirstIssueAchievement TimeTrackerAchievement].map do |type|
      Achievement.create!(type: type, user: @actor)
    end
    service = PervokaAchievement::NotificationClaims
    batches = parallel { service.claim(User.find(@actor.id)) }
    ids = batches.flat_map { |batch| batch[:notifications].map { |notification| notification[:id] } }
    expect(ids).to match_array(awards.map(&:id))
    tokens = batches.filter_map { |batch| batch[:token] }
    expect(tokens).not_to be_empty
    expect(Achievement.where(id: ids).pluck(:notified_at)).to all(be_nil)
    results = parallel { tokens.sum { |token| service.acknowledge(User.find(@actor.id), token) } }
    expect(results.sum).to eq(awards.size)
    expect(Achievement.where(id: ids, notified_at: nil)).to be_empty
  end

  it 'saves the first visibility setting from several tabs at the same time' do
    results = parallel { |index| AchievementUserSetting.update_visibility!(User.find(@actor.id), index.even?) }
    expect(results).to all(be(true))
    expect(AchievementUserSetting.where(user_id: @actor.id).count).to eq(1)
  ensure
    AchievementUserSetting.where(user_id: @actor.id).delete_all
  end

  it 'counts a custom rule once for each event and never after it was disabled' do
    @rule = CustomAchievementRule.create!(title: 'Parallel fixture', description: 'Test', enabled: true,
      event_name: 'wiki.updated', condition_json: '{"always":true}', target_count: 1000)
    others = Array.new(3) do
      User.create!(login: "pervoka-peer-#{SecureRandom.hex(8)}", firstname: 'Synthetic', lastname: 'Peer',
                   mail: "#{SecureRandom.hex(8)}@example.test", status: User::STATUS_ACTIVE)
    end
    actors = [@actor] + others
    packets = actors.map do |actor|
      Array.new(10) do
        { 'actor_id' => actor.id, 'subject_id' => 1, 'occurred_at' => Time.current.utc.iso8601(6),
          'schema_version' => 5, 'event_id' => SecureRandom.uuid }
      end
    end
    deliver = ->(packet) { PervokaAchievement::DomainEventJob.perform_now('wiki.updated', packet) }
    # Four different users at once, and every event is delivered twice.
    parallel { |index| (packets[index] + packets[index]).each(&deliver) }
    counts = -> { CustomAchievementReceipt.where(custom_achievement_rule_id: @rule.id).group(:user_id).count }
    expect(counts.call).to eq(actors.to_h { |actor| [actor.id, 10] })

    after_disabling = nil
    parallel do |index|
      if index == 3
        rule = CustomAchievementRule.find(@rule.id)
        rule.with_lock { rule.update!(enabled: false) }
        after_disabling = counts.call
      else
        10.times { deliver.call(packets[index].first.merge('event_id' => SecureRandom.uuid)) }
      end
    end
    expect(counts.call).to eq(after_disabling)
    earlier = packets.first.first.merge('event_id' => SecureRandom.uuid)
    CustomAchievementRule.find(@rule.id).update!(enabled: true)
    deliver.call(earlier)
    expect(counts.call).to eq(after_disabling)
  ensure
    CustomAchievementReceipt.where(custom_achievement_rule_id: @rule.id).delete_all if @rule
    others&.each do |other|
      Achievement.where(user_id: other.id).delete_all
      other.destroy!
    end
  end

  it 'allows at most one successful first observation across independent connections' do
    results = parallel do
      User.transaction do
        User.lock.find(@actor.id)
        FirstAchievementOccurrence.resolve(@actor.id, 'issue.created', SecureRandom.uuid, Time.current, true)
      end
    end
    expect(results.count(true)).to eq(1)
    expect(results.count(false)).to eq(3)
  end
end
