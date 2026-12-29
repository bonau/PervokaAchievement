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

  it 'allows at most one successful first observation across independent connections' do
    results = parallel { FirstAchievementOccurrence.observe(@actor.id, 'issue.created') { true } }
    expect(results.count(true)).to eq(1)
    expect(results.count(false)).to eq(3)
  end
end
