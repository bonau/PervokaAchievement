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

  # A core event as the model patches capture it, with the number as its hours.
  def capture(hours)
    PervokaAchievement::DomainEvents.capture(@actor, 'time_entry.created', @actor.id, { 'hours' => hours, 'project_id' => 1 })
  end

  def sent
    @packets.map { |packet| packet['lines'] || packet['hours'] }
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

  # Rails runs commit callbacks of a nested transaction early in such a case.
  # Both kinds of events, from a source that is committed or rolled back late.
  { 'a plugin event' => ->(spec, number) { spec.emit(number) },
    'a core event' => ->(spec, number) { spec.capture(number) } }.each do |kind, send_event|
    it "queues #{kind} once, only when a transaction that is not joinable commits" do
      queued_while_open = []
      allow(job).to receive(:perform_later) do |_, packet|
        queued_while_open << User.connection.transaction_open?
        @packets << packet
      end
      source = lambda do |offset, &finish|
        User.transaction(joinable: false) do
          send_event.call(self, offset + 1)
          User.transaction { send_event.call(self, offset + 2) }
          User.transaction do
            send_event.call(self, offset + 3)
            raise ActiveRecord::Rollback
          end
          User.transaction do
            send_event.call(self, offset + 4)
            User.transaction(requires_new: true, joinable: false) { User.transaction { send_event.call(self, offset + 5) } }
          end
          expect(@packets).to be_empty
          finish&.call
        end
      end
      source.call(10) { raise ActiveRecord::Rollback }
      expect { source.call(20) { raise 'source failed' } }.to raise_error('source failed')
      expect(@packets).to be_empty
      source.call(30)
      expect(sent).to match_array([31, 32, 34, 35])
      expect(queued_while_open).to all(be(false))
    end

    it "does not award #{kind} whose source is rolled back outside a committed savepoint" do
      api.define_achievement('sample_plugin:any', event: event, condition: { 'always' => true })
      api.define_achievement('sample_plugin:core', event: 'time_entry.created', condition: { 'always' => true })
      allow(job).to receive(:perform_later) { |name, packet| job.new.perform(name, packet) || true }
      outer = lambda do |committed|
        User.transaction(joinable: false) do
          User.transaction { send_event.call(self, 1) }
          raise ActiveRecord::Rollback unless committed
        end
        @actor.achievements.reload.where("type LIKE 'sample_plugin:%'").count
      end
      expect([outer.call(false), outer.call(true)]).to eq([0, 1])
    end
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

  # Real SQL errors: on PostgreSQL one aborts the transaction that it runs in.
  [true, false].each do |handled|
    it "keeps every change when a subscriber's query fails and it #{handled ? 'handles' : 'raises'} the error" do
      failures = []
      subscriber = ActiveSupport::Notifications.subscribe(/\Aevent_(rejected|failed)\.pervoka_achievement\z/) do |*, data|
        failures << [data[:reason], ActiveRecord::Base.connection.transaction_open?]
        ActiveRecord::Base.connection.select_values('SELECT missing_column FROM achievement_identities')
      rescue ActiveRecord::StatementInvalid
        raise unless handled
      end
      api.define_achievement('sample_plugin:adopted', event: 'journal.created', condition: { 'always' => true },
                                                      replaces: 'LegacyReviewAchievement')
      job.perform_now('journal.created', { 'actor_id' => @actor.id, 'subject_id' => 1, 'schema_version' => 5,
                                           'event_id' => SecureRandom.uuid, 'occurred_at' => Time.current.utc.iso8601(6),
                                           'plugin_definitions' => [], 'notes_present' => true, 'notes_length' => 5 })
      expect(@actor.achievements.pluck(:type)).to eq(['FirstCommentAchievement'])
      User.transaction do
        expect(api.emit(event, user: @actor, subject_id: 1, facts: {})).to be(false)
        @actor.update!(firstname: 'Kept')
      end
      expect(@actor.reload.firstname).to eq('Kept')
      expect(failures).to eq([['identity_unbound', false], ['invalid_schema', false]])
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber)
    end
  end

  it 'tells subscribers once, after the outermost transaction has ended, committed or not' do
    seen = []
    subscriber = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') do |*, data|
      seen << [data[:event_name], ActiveRecord::Base.connection.transaction_open?]
    end
    reject = ->(name) { api.emit("sample_plugin.unknown.#{name}", user: @actor, subject_id: 1) }
    names = -> { seen.map { |name, _| name.split('.').last } }
    User.transaction do
      reject.call('one')
      User.transaction(requires_new: true) { reject.call('two') }
      User.transaction(requires_new: true) do
        reject.call('three')
        raise ActiveRecord::Rollback
      end
      expect(seen).to be_empty
    end
    expect(names.call).to match_array(%w[one two three])
    User.transaction do
      User.transaction(requires_new: true) { reject.call('four') }
      raise ActiveRecord::Rollback
    end
    reject.call('five')
    expect(names.call.last(2)).to eq(%w[four five])
    expect(seen.map(&:last)).to all(be(false))
    expect(seen.size).to eq(5)
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  # Rails runs commit callbacks of a savepoint early inside such a transaction.
  it 'waits for a transaction that is not joinable, whatever happens to savepoints inside it' do
    seen = []
    subscriber = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') do |*, data|
      seen << [data[:event_name].split('.').last, ActiveRecord::Base.connection.transaction_open?]
    end
    reject = ->(name) { api.emit("sample_plugin.unknown.#{name}", user: @actor, subject_id: 1) }
    names = %w[direct committed rolledback nested inner]
    [true, false].each do |committed|
      seen.clear
      User.transaction(joinable: false) do
        reject.call('direct')
        User.transaction { reject.call('committed') }
        User.transaction do
          reject.call('rolledback')
          raise ActiveRecord::Rollback
        end
        User.transaction do
          reject.call('nested')
          User.transaction(requires_new: true, joinable: false) { User.transaction { reject.call('inner') } }
        end
        expect(seen).to be_empty
        raise ActiveRecord::Rollback unless committed
      end
      expect(seen).to match_array(names.map { |name| [name, false] })
    end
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
