require_relative '../spec_helper'
require 'timeout'

RSpec.describe 'Plugin report transaction boundaries', type: :model do
  self.use_transactional_tests = false

  let(:api) { PervokaAchievement::Api }
  let(:job) { PervokaAchievement::DomainEventJob }

  before do
    @actor = User.create!(login: "pervoka-report-#{SecureRandom.hex(8)}", firstname: 'Synthetic', lastname: 'Report',
                          mail: "#{SecureRandom.hex(8)}@example.test", status: User::STATUS_ACTIVE)
    allow(Mailer).to receive(:achievement_unlocked).and_return(double(deliver_later: nil))
    allow(Redmine::Plugin).to receive(:installed?).and_call_original
    allow(Redmine::Plugin).to receive(:installed?).with('sample_plugin').and_return(true)
  end

  after do
    ActiveSupport::Notifications.unsubscribe(@subscriber) if @subscriber
    if @actor
      Achievement.where(user_id: @actor.id).delete_all
      @actor.destroy!
    end
    api.reset!
  end

  # Two actual independent InnoDB connections. The contender changes many
  # rows, making it much more expensive to roll back than the source/worker.
  # The reporter locks the victim row and then requests the contender's row;
  # the contender requests the victim row. No mocked database error.
  def with_native_mysql_deadlock
    skip 'InnoDB-specific rollback behavior' unless AchievementSetting.connection.adapter_name.match?(/mysql/i)

    keys = 34.times.map { "ReportDeadlock#{SecureRandom.hex(8)}" }
    rows = keys.map { |key| AchievementSetting.create!(achievement_type: key, enabled: true, custom_points: 0) }
    victim, later, *heavy = rows
    ready = Queue.new
    proceed = Queue.new
    attempting = Queue.new

    contender = Thread.new do
      AchievementSetting.connection_pool.with_connection do
        AchievementSetting.transaction do
          connection = AchievementSetting.connection
          # MySQL may choose a full table scan for an IN-list on a tiny test
          # table, locking the victim row before the cycle is constructed.
          # Force individual PK updates and PK lock reads only.
          table = AchievementSetting.quoted_table_name
          heavy.each do |row|
            connection.execute("UPDATE #{table} FORCE INDEX (PRIMARY) SET custom_points = 1 WHERE id = #{Integer(row.id)}")
          end
          ready << true
          proceed.pop
          attempting << true
          connection.execute("SELECT id FROM #{table} FORCE INDEX (PRIMARY) WHERE id = #{Integer(victim.id)} FOR UPDATE")
        end
      end
      :committed
    end

    Timeout.timeout(30) { ready.pop }
    conflict = lambda do
      connection = AchievementSetting.connection
      table = AchievementSetting.quoted_table_name
      connection.execute("SELECT id FROM #{table} FORCE INDEX (PRIMARY) WHERE id = #{Integer(victim.id)} FOR UPDATE")
      proceed << true
      Timeout.timeout(30) { attempting.pop }
      connection.execute("SELECT id FROM #{table} FORCE INDEX (PRIMARY) WHERE id = #{Integer(heavy.first.id)} FOR UPDATE")
    end
    yield victim, later, conflict
    expect(Timeout.timeout(30) { contender.value }).to eq(:committed)
  ensure
    proceed&.push(true)
    contender&.join(5)
    AchievementSetting.where(achievement_type: keys).delete_all if keys
  end

  it 'propagates a native subscriber deadlock into the source transaction, not a false result' do
    with_native_mysql_deadlock do |victim, later, conflict|
      @subscriber = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') { conflict.call }
      expect do
        AchievementSetting.transaction do
          victim.update_columns(custom_points: 8)
          api.emit('sample_plugin.report.missing', user: @actor, subject_id: 1)
          later.update_columns(custom_points: 9) # cannot run if the earlier transaction died
        end
      end.to raise_error(ActiveRecord::Deadlocked)
      expect(victim.reload.custom_points).to eq(0)
      expect(later.reload.custom_points).to eq(0)
    end
  end

  it 'rolls back all awards and retries the worker after a native subscriber deadlock' do
    previous = job.queue_adapter
    adapter = ActiveJob::QueueAdapters::TestAdapter.new
    job.queue_adapter = adapter
    api.define_achievement('sample_plugin:unbound', event: 'journal.created',
      condition: { 'always' => true }, replaces: 'ReportLegacyAchievement')
    api.define_achievement('sample_plugin:healthy', event: 'journal.created', condition: { 'always' => true })
    facts = { 'actor_id' => @actor.id, 'subject_id' => 1, 'schema_version' => 5,
      'event_id' => SecureRandom.uuid, 'occurred_at' => Time.current.utc.iso8601(6),
      'notes_present' => true, 'notes_length' => 5,
      'plugin_definitions' => %w[sample_plugin:unbound sample_plugin:healthy] }

    with_native_mysql_deadlock do |_victim, _later, conflict|
      @subscriber = ActiveSupport::Notifications.subscribe('event_failed.pervoka_achievement') { conflict.call }
      job.perform_now('journal.created', facts)
      expect(@actor.achievements.reload).to be_empty
      expect(adapter.enqueued_jobs.size).to eq(1)
    end
    ActiveSupport::Notifications.unsubscribe(@subscriber)
    @subscriber = nil

    ActiveJob::Base.execute(adapter.enqueued_jobs.first)
    expect(@actor.achievements.reload.pluck(:type)).to match_array(%w[FirstCommentAchievement sample_plugin:healthy])
  ensure
    job.queue_adapter = previous if previous
  end

  # How a subscriber can hide the deadlock that it caused. In each case InnoDB
  # has already rolled back everything before it.
  {
    'rescues it' => ->(conflict) { conflict.call rescue nil },
    'rescues it and raises its own error' => ->(conflict) { conflict.call rescue raise('own error') }
  }.each do |description, subscriber|
    it "keeps the source transaction atomic when a subscriber #{description}, next to a healthy subscriber" do
      healthy = 0
      with_native_mysql_deadlock do |victim, later, conflict|
        @subscriber = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') { subscriber.call(conflict) }
        other = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') { healthy += 1 }
        expect do
          AchievementSetting.transaction do
            victim.update_columns(custom_points: 8)
            api.emit('sample_plugin.report.missing', user: @actor, subject_id: 1)
            later.update_columns(custom_points: 9)
          end
        end.to raise_error(ActiveRecord::Deadlocked)
        expect([victim.reload.custom_points, later.reload.custom_points]).to eq([0, 0])
      ensure
        ActiveSupport::Notifications.unsubscribe(other) if other
      end
      expect(healthy).to be > 0
    end

    it "retries the whole worker transaction when a subscriber #{description}" do
      previous = job.queue_adapter
      adapter = ActiveJob::QueueAdapters::TestAdapter.new
      job.queue_adapter = adapter
      api.define_achievement('sample_plugin:unbound', event: 'journal.created',
        condition: { 'always' => true }, replaces: 'ReportLegacyAchievement')
      api.define_achievement('sample_plugin:healthy', event: 'journal.created', condition: { 'always' => true })
      facts = { 'actor_id' => @actor.id, 'subject_id' => 1, 'schema_version' => 5, 'event_id' => SecureRandom.uuid,
                'occurred_at' => Time.current.utc.iso8601(6), 'notes_present' => true, 'notes_length' => 5,
                'plugin_definitions' => %w[sample_plugin:unbound sample_plugin:healthy] }
      with_native_mysql_deadlock do |_victim, _later, conflict|
        @subscriber = ActiveSupport::Notifications.subscribe('event_failed.pervoka_achievement') { subscriber.call(conflict) }
        job.perform_now('journal.created', facts)
        expect(@actor.achievements.reload).to be_empty
        expect(adapter.enqueued_jobs.size).to eq(1)
      end
      ActiveSupport::Notifications.unsubscribe(@subscriber)
      @subscriber = nil
      ActiveJob::Base.execute(adapter.enqueued_jobs.first)
      expect(@actor.achievements.reload.pluck(:type)).to match_array(%w[FirstCommentAchievement sample_plugin:healthy])
    ensure
      job.queue_adapter = previous if previous
    end
  end

  it 'does not mistake the missing savepoint of a subscriber for a lost transaction' do
    skip 'MySQL error 1305' unless ActiveRecord::Base.connection.adapter_name.match?(/mysql/i)

    @subscriber = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') do
      ActiveRecord::Base.connection.execute('RELEASE SAVEPOINT somebody_elses_savepoint')
    end
    User.transaction do
      @actor.update!(firstname: 'Kept')
      expect(api.emit('sample_plugin.report.missing', user: @actor, subject_id: 1)).to be(false)
    end
    expect(@actor.reload.firstname).to eq('Kept')
  end

  it 'contains a transient observer exception after commit or outside a source transaction' do
    @subscriber = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') do
      raise ActiveRecord::Deadlocked, 'synthetic diagnostic failure'
    end
    expect(ActiveRecord::Base.connection.transaction_open?).to be(false)
    expect(api.emit('sample_plugin.report.missing', user: @actor, subject_id: 1)).to be(false)
    expect(@actor.reload).to be_persisted
  end

  it 'does not hide a transient exception inside a Rails multi-subscriber error aggregate' do
    skip 'No fanout aggregate in this Rails version' unless defined?(ActiveSupport::Notifications::InstrumentationSubscriberError)

    first = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') { raise 'observer failed' }
    @subscriber = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') do
      raise ActiveRecord::Deadlocked, 'synthetic grouped error'
    end
    expect do
      User.transaction do
        @actor.update!(firstname: 'Should roll back')
        api.emit('sample_plugin.report.missing', user: @actor, subject_id: 1)
      end
    end.to raise_error(ActiveRecord::Deadlocked)
    expect(@actor.reload.firstname).to eq('Synthetic')
  ensure
    ActiveSupport::Notifications.unsubscribe(first) if first
  end

  it 'propagates a transient fact lookup error rather than continuing an open source transaction' do
    api.define_event('sample_plugin.report.created', fields: {})
    allow(PervokaAchievement::PluginDefinitions).to receive(:effective_keys).and_raise(ActiveRecord::Deadlocked)
    expect do
      User.transaction do
        @actor.update!(firstname: 'Should roll back')
        api.emit('sample_plugin.report.created', user: @actor, subject_id: 1)
      end
    end.to raise_error(ActiveRecord::Deadlocked)
    expect(@actor.reload.firstname).to eq('Synthetic')
  end
end
