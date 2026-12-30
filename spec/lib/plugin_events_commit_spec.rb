require_relative '../spec_helper'
require 'timeout'

RSpec.describe 'Plugin event delivery with real transactions', type: :model do
  # Commit order, savepoints and row locks need real commits.
  self.use_transactional_tests = false

  let(:api) { PervokaAchievement::Api }
  let(:job) { PervokaAchievement::DomainEventJob }
  let(:event) { 'sample_plugin.review.completed' }
  let(:type) { 'sample_plugin:lines' }

  before do
    @actor = User.create!(login: "pervoka-plugin-#{SecureRandom.hex(8)}", firstname: 'Synthetic', lastname: 'Actor',
                          mail: "#{SecureRandom.hex(8)}@example.test", status: User::STATUS_ACTIVE)
    allow(Mailer).to receive(:achievement_unlocked).and_return(double(deliver_later: nil))
    allow(Redmine::Plugin).to receive(:installed?).and_call_original
    allow(Redmine::Plugin).to receive(:installed?).with('sample_plugin').and_return(true)
    api.define_event(event, fields: { 'lines' => 'number' })
    api.define_achievement(type, event: event, condition: { 'always' => true }, target_count: 1000,
                                 increment_field: 'lines')
    @packets = []
    allow(job).to receive(:perform_later) { |_, packet| @packets << packet }
  end

  after do
    [Achievement, AchievementProgress, AchievementEventReceipt].each do |model|
      model.where(user_id: @actor.id).delete_all
    end
    @actor.destroy!
    api.reset!
  end

  def emit(lines)
    api.emit(event, user: @actor, subject_id: 1, facts: { 'lines' => lines })
  end

  def sent
    @packets.map { |packet| packet['lines'] }
  end

  it 'publishes at once without a transaction and reports a refused queue as false' do
    expect(emit(1)).to be(true)
    expect(sent).to eq([1])
    allow(job).to receive(:perform_later).and_return(false)
    expect(emit(2)).to be(false)
    allow(job).to receive(:perform_later).and_raise(StandardError)
    expect(emit(3)).to be(false)
  end

  it 'publishes after the outermost commit and drops only what was rolled back' do
    User.transaction do
      emit(1)
      User.transaction(requires_new: true) do
        emit(2)
        raise ActiveRecord::Rollback
      end
      User.transaction(requires_new: true) { emit(3) }
      User.transaction { emit(4) }
      expect(sent).to be_empty
    end
    expect(sent).to eq([1, 3, 4])
    User.transaction do
      User.transaction(requires_new: true) { emit(5) }
      raise ActiveRecord::Rollback
    end
    expect(sent).to eq([1, 3, 4])
  end

  it 'reports a queue failure after commit without breaking the committed caller' do
    failures = []
    subscriber = ActiveSupport::Notifications.subscribe('event_failed.pervoka_achievement') do |*, data|
      failures << data
    end
    allow(job).to receive(:perform_later).and_raise(StandardError)
    accepted = User.transaction { emit(1) }
    expect(accepted).to be(true)
    expect(failures).to eq([{ event_name: event, achievement_key: nil, reason: 'enqueue_failed' }])
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  it 'counts weighted redeliveries once under concurrent workers and awards once' do
    8.times { emit(10) }
    first = @packets.dup
    run = lambda do |packets|
      workers = Array.new(4) do
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            packets.shuffle.each { |item| job.perform_now(event, item) }
          end
        end
      end
      Timeout.timeout(45) { workers.each(&:value) }
    ensure
      workers&.each { |worker| worker.join(5) }
    end
    run.call(first)
    progress = AchievementProgress.find_by!(user_id: @actor.id, achievement_type: type)
    expect(progress.current_count).to eq(80)
    expect(AchievementEventReceipt.where(user_id: @actor.id).count).to eq(8)
    4.times { emit(500) }
    run.call(@packets - first)
    expect(Achievement.where(user_id: @actor.id, type: type).count).to eq(1)
    expect(progress.reload.current_count).to eq(1080)
  end
end
