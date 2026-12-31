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
    [@subscriber, @writer].compact.each { |subscriber| ActiveSupport::Notifications.unsubscribe(subscriber) }
    AchievementSetting.where(achievement_type: @written).delete_all if @written
    if @actor
      Achievement.where(user_id: @actor.id).delete_all
      @actor.destroy!
    end
    api.reset!
  end

  # Two actual independent InnoDB connections. The contender changes many
  # rows, making it much more expensive to roll back than the source/worker.
  # The subscriber locks the victim row and then requests the contender's row;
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

  # The first subscriber runs into a real deadlock, which makes InnoDB roll back
  # everything on its connection. The second one then writes on that connection.
  def subscribe_pair(event_name, conflict, outcome)
    @hit = []
    @written = []
    @subscriber = ActiveSupport::Notifications.subscribe("#{event_name}.pervoka_achievement") do
      AchievementSetting.transaction { conflict.call }
    rescue ActiveRecord::Deadlocked => error
      @hit << error.class
      raise if outcome == :raises
      raise 'own error' if outcome == :raises_another
    end
    @writer = ActiveSupport::Notifications.subscribe("#{event_name}.pervoka_achievement") do
      @written << AchievementSetting.create!(achievement_type: "ReportWriter#{SecureRandom.hex(8)}", enabled: true).achievement_type
    end
  end

  [:raises, :rescues, :raises_another].each do |outcome|
    context "when a subscriber deadlocks and #{outcome.to_s.tr('_', ' ')}, and a later one writes" do
      [true, false].each do |committed|
        it "keeps the source transaction whole after its #{committed ? 'commit' : 'rollback'}" do
          with_native_mysql_deadlock do |victim, later, conflict|
            subscribe_pair('event_rejected', conflict, outcome)
            AchievementSetting.transaction do
              victim.update_columns(custom_points: 8)
              expect(api.emit('sample_plugin.report.missing', user: @actor, subject_id: 1)).to be(false)
              expect(@hit + @written).to be_empty
              later.update_columns(custom_points: 9)
              raise ActiveRecord::Rollback unless committed
            end
            expect([victim, later].map { |row| row.reload.custom_points }).to eq(committed ? [8, 9] : [0, 0])
            expect(@hit).to eq([ActiveRecord::Deadlocked])
            expect(AchievementSetting.where(achievement_type: @written).count).to eq(1)
          end
        end
      end

      it 'keeps a source transaction whole that is not joinable, also around a savepoint' do
        with_native_mysql_deadlock do |victim, later, conflict|
          subscribe_pair('event_rejected', conflict, outcome)
          AchievementSetting.transaction(joinable: false) do
            victim.update_columns(custom_points: 8)
            AchievementSetting.transaction { api.emit('sample_plugin.report.missing', user: @actor, subject_id: 1) }
            expect(@hit + @written).to be_empty
            later.update_columns(custom_points: 9)
            raise ActiveRecord::Rollback
          end
          expect([victim, later].map { |row| row.reload.custom_points }).to eq([0, 0])
          expect(@hit).to eq([ActiveRecord::Deadlocked])
          expect(AchievementSetting.where(achievement_type: @written).count).to eq(1)
        end
      end

      it 'keeps all awards of the worker without a retry' do
        previous = job.queue_adapter
        adapter = ActiveJob::QueueAdapters::TestAdapter.new
        job.queue_adapter = adapter
        api.define_achievement('sample_plugin:unbound', event: 'journal.created',
          condition: { 'always' => true }, replaces: 'ReportLegacyAchievement')
        api.define_achievement('sample_plugin:healthy', event: 'journal.created', condition: { 'always' => true })
        with_native_mysql_deadlock do |_victim, _later, conflict|
          subscribe_pair('event_failed', conflict, outcome)
          job.perform_now('journal.created', {
            'actor_id' => @actor.id, 'subject_id' => 1, 'schema_version' => 5, 'event_id' => SecureRandom.uuid,
            'occurred_at' => Time.current.utc.iso8601(6), 'notes_present' => true, 'notes_length' => 5,
            'plugin_definitions' => %w[sample_plugin:unbound sample_plugin:healthy]
          })
          expect(@hit).to eq([ActiveRecord::Deadlocked])
          expect(AchievementSetting.where(achievement_type: @written).count).to eq(1)
          expect(@actor.achievements.reload.pluck(:type)).to match_array(%w[FirstCommentAchievement sample_plugin:healthy])
          expect(adapter.enqueued_jobs).to be_empty
        end
      ensure
        job.queue_adapter = previous if previous
      end
    end
  end

  it 'contains a transient observer exception after commit or outside a source transaction' do
    @subscriber = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') do
      raise ActiveRecord::Deadlocked, 'synthetic diagnostic failure'
    end
    expect(ActiveRecord::Base.connection.transaction_open?).to be(false)
    expect(api.emit('sample_plugin.report.missing', user: @actor, subject_id: 1)).to be(false)
    expect(@actor.reload).to be_persisted
  end

  it 'saves the source although several subscribers fail' do
    first = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') { raise 'observer failed' }
    @subscriber = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') do
      raise ActiveRecord::Deadlocked, 'synthetic grouped error'
    end
    User.transaction do
      @actor.update!(firstname: 'Saved')
      expect(api.emit('sample_plugin.report.missing', user: @actor, subject_id: 1)).to be(false)
    end
    expect(@actor.reload.firstname).to eq('Saved')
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
