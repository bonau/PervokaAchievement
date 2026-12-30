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
    api.register_achievement(:commit_fixture)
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
      Achievement.transaction(requires_new: true) { FirstLoveAchievement.create!(user: @actor) }
      api.award(:commit_fixture, @actor)
      Achievement.create!(user: @actor, custom_achievement_rule: @rule)
      expect(payloads).to be_empty
    end
    expect(payloads.size).to eq(3)
    expect(payloads.all? { |_, visible| visible }).to be(true)
    expect(@actor.achievements.count).to eq(3)
    expect(Mailer).to have_received(:achievement_unlocked).exactly(3).times
    Achievement.transaction do
      Achievement.transaction(requires_new: true) { FirstCommentAchievement.create!(user: @actor) }
      raise ActiveRecord::Rollback
    end
    expect(payloads.size).to eq(3)
    expect(@actor.achievements.where(type: 'FirstCommentAchievement')).to be_empty
  end

  it 'retries transient evaluation failures instead of silently losing the event' do
    packet = { 'actor_id' => @actor.id, 'notes_present' => true, 'notes_length' => 200 }
    previous = PervokaAchievement::DomainEventJob.queue_adapter
    adapter = ActiveJob::QueueAdapters::TestAdapter.new
    PervokaAchievement::DomainEventJob.queue_adapter = adapter
    failure = ActiveRecord::Deadlocked.new('synthetic transient error')
    allow(PervokaAchievement::BuiltinRules).to receive(:award).and_wrap_original do |method, seed, actor|
      raise failure if seed.legacy_type == 'DetailedReporterAchievement'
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
        raise error_class, 'synthetic transient error' if seed.legacy_type == 'DetailedReporterAchievement'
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

  it 'serializes independent legitimate award and progress calls' do
    api = PervokaAchievement::Api
    api.register_achievement(:concurrent_award_fixture)
    api.register_achievement(:concurrent_progress_fixture, target_count: 80)
    parallel do
      20.times do
        actor = User.find(@actor.id)
        api.award(:concurrent_award_fixture, actor)
        api.increment_progress(:concurrent_progress_fixture, actor)
      end
    end
    expect(@actor.achievements.where(type: 'ConcurrentAwardFixtureAchievement').count).to eq(1)
    expect(@actor.achievements.where(type: 'ConcurrentProgressFixtureAchievement').count).to eq(1)
    expect(AchievementProgress.find_by!(user_id: @actor.id, achievement_type: 'ConcurrentProgressFixtureAchievement').current_count).to eq(80)
    expect(@actor.reload.status).to eq(User::STATUS_ACTIVE)
  end

  it 'atomically claims and acknowledges a committed notification across real connections' do
    awards = [FirstLoveAchievement, CreateFirstIssueAchievement, TimeTrackerAchievement].map do |klass|
      klass.create!(user: @actor)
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
