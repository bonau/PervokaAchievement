require_relative '../spec_helper'

RSpec.describe PervokaAchievement::PluginEvents do
  fixtures :users, :email_addresses

  let(:api) { PervokaAchievement::Api }
  let(:job) { PervokaAchievement::DomainEventJob }
  let(:user) { User.find(2) }
  let(:event) { 'sample_plugin.review.completed' }
  let(:facts) { { 'approved' => true, 'lines' => 5, 'note' => 'ok' } }
  let(:reports) { [] }

  before do
    allow(Mailer).to receive(:achievement_unlocked).and_return(double(deliver_later: nil))
    allow(Redmine::Plugin).to receive(:installed?).and_call_original
    allow(Redmine::Plugin).to receive(:installed?).with('sample_plugin').and_return(true)
    allow(job).to receive(:perform_later) do |name, packet|
      job.perform_now(name, JSON.parse(JSON.generate(packet)))
      true
    end
    @subscribers = %w[event_rejected event_failed].map do |kind|
      ActiveSupport::Notifications.subscribe("#{kind}.pervoka_achievement") { |*, payload| reports << [kind, payload] }
    end
    api.define_event(event, fields: { 'approved' => 'boolean', 'lines' => 'number', 'note' => 'string' })
  end

  after do
    @subscribers.each { |subscriber| ActiveSupport::Notifications.unsubscribe(subscriber) }
    api.reset!
  end

  # Transactional examples always have an open transaction, as emit sees it.
  def emit(values = facts, **options)
    Achievement.transaction { api.emit(event, **{ user: user, subject_id: 9, facts: values }.merge(options)) }
  end

  def reasons
    reports.map { |_, payload| payload[:reason] }
  end

  def define(key, **options)
    api.define_achievement("sample_plugin:#{key}", **{ event: event, condition: { 'always' => true } }.merge(options))
  end

  def progress(key)
    AchievementProgress.find_by(user_id: user.id, achievement_type: "sample_plugin:#{key}")&.current_count
  end

  it 'awards once on a match and gives subscribers a stable key and the definition' do
    definition = define(:approved, condition: { 'field' => 'approved', 'op' => 'eq', 'value' => true }, points: 25)
    payloads = []
    api.on(:achievement_unlocked) { |payload| payloads << payload }
    expect(emit(facts.merge('approved' => false))).to be(true)
    expect(user.awarded?(definition)).to be(false)
    2.times { expect(emit).to be(true) }
    expect(user.achievements.where(type: 'sample_plugin:approved').count).to eq(1)
    expect(payloads.size).to eq(1)
    expect(payloads.first).to include(achievement_key: 'sample_plugin:approved', achievement_definition: definition)
    expect(payloads.first).not_to have_key(:achievement_class)
    expect(user.achievement_score).to eq(25)
  end

  it 'gives built-in awards the same payload, with their type as the key' do
    payloads = []
    api.on(:achievement_unlocked) { |payload| payloads << payload }
    Achievement.transaction(requires_new: true) { Achievement.create!(type: 'FirstLoveAchievement', user: user) }
    expect(payloads.first).to include(achievement_key: 'FirstLoveAchievement',
      achievement_definition: Achievement.definition_for_type('FirstLoveAchievement'))
    expect(payloads.first).not_to have_key(:achievement_class)
  end

  it 'accumulates a declared contribution and counts one deduplication key once' do
    define(:lines, target_count: 20, increment_field: 'lines')
    define(:times, target_count: 3)
    3.times { emit(dedup_key: 'review-1') }
    expect([progress(:lines), progress(:times)]).to eq([5, 1])
    emit(facts.merge('lines' => 14))
    expect(user.achievements.where(type: 'sample_plugin:lines')).to be_empty
    emit(facts.merge('lines' => 4))
    expect(progress(:lines)).to eq(23)
    expect(user.achievements.where(type: %w[sample_plugin:lines sample_plugin:times]).count).to eq(2)
  end

  it 'derives the event ID from the exact event, user and key bytes' do
    ids = []
    allow(job).to receive(:perform_later) { |_, packet| ids << packet['event_id'] }
    ['é', 'é', "e\u0301"].each { |key| emit(dedup_key: key) }
    emit(dedup_key: 'é', user: User.find(1))
    2.times { emit }
    expect(ids).to all(match(PervokaAchievement::RuleEngine::UUID))
    expect(ids.uniq.size).to eq(5)
    expect(ids.first).to eq(ids.second)
  end

  it 'skips and reports a contribution that is not a positive bounded integer' do
    define(:lines, target_count: 20, increment_field: 'lines')
    [0, -1, 1.5, 1_000_001].each { |lines| expect(emit(facts.merge('lines' => lines))).to be(true) }
    expect(reasons).to eq(['invalid_contribution'] * 4)
    expect(progress(:lines)).to be_nil
  end

  it 'rejects facts that do not match the declaration exactly' do
    [facts.except('note'), facts.merge('extra' => 1), facts.merge('lines' => '5'), facts.merge('lines' => Float::NAN),
     facts.merge('note' => 'a' * 513), facts.merge('note' => "\xFF".b), facts.merge(lines: 1), nil,
     facts.merge('actor_id' => 1)].each { |values| expect(emit(values)).to be(false), values.inspect }
    expect(reports.map(&:first).uniq).to eq(['event_rejected'])
    expect(reasons.uniq).to eq(['invalid_schema'])
  end

  it 'returns false with a fixed reason for every other rejection' do
    expect(api.emit('issue.created', user: user, subject_id: 1)).to be(false)
    expect(emit(user: nil)).to be(false)
    expect(emit(user: User.anonymous)).to be(false)
    expect(emit(user: User.where(status: User::STATUS_LOCKED).first)).to be(false)
    expect(emit(subject_id: nil)).to be(false)
    ['', 'a' * 201, "\xFF", 5].each { |key| expect(emit(dedup_key: key)).to be(false) }
    fields = 20.times.to_h { |index| ["f#{index}", 'string'] }
    api.define_event('sample_plugin.large.event', fields: fields)
    large = fields.transform_values { 'a' * 500 }
    expect(api.emit('sample_plugin.large.event', user: user, subject_id: 1, facts: large)).to be(false)
    expect(reasons).to eq(%w[unknown_event invalid_user invalid_user invalid_user invalid_schema] +
                          (['invalid_dedup_key'] * 4) + ['payload_too_large'])
  end

  it 'returns false for a broken event name or fact key and leaves the transaction of the caller usable' do
    broken = ["sample_plugin.\xFF.x", "sample_plugin.\xFF.x".b, event.encode('UTF-16LE'),
              event.dup.force_encoding('UTF-7'), event.dup.force_encoding('ISO-2022-JP'), nil, [event], 'a' * 5000]
    results = Achievement.transaction do
      names = broken.map { |name| api.emit(name, user: user, subject_id: 1, facts: facts) }
      keys = ["\xFF", 'note'.encode('UTF-16LE')].map { |key| emit(facts.except('note').merge(key => 'x')) }
      user.update!(firstname: 'Saved')
      names + keys
    end
    expect(results).to eq([false] * 10)
    expect(user.reload.firstname).to eq('Saved')
    expect(reasons).to eq((['unknown_event'] * 8) + (['invalid_schema'] * 2))
    expect(reports.first(8).map { |_, payload| payload[:event_name] }.uniq).to eq(['(invalid)'])
  end

  it 'never puts facts, the deduplication key or an error text in a report' do
    allow(Rails.logger).to receive(:error)
    define(:broken)
    allow(AchievementSetting).to receive(:enabled?).and_raise(StandardError, 'private-error')
    emit(facts.merge('note' => 'private-note'), dedup_key: 'private-key')
    emit(facts.merge('note' => 'private-note', 'extra' => 1), dedup_key: 'private-key')
    api.emit("private-name\n", user: user, subject_id: 1)
    expect(reasons).to eq(%w[delivery_failed invalid_schema unknown_event])
    expect(reports.map { |_, payload| payload.keys }.uniq).to eq([[:event_name, :achievement_key, :reason]])
    expect(reports.inspect).not_to include('private')
    expect(Rails.logger).not_to have_received(:error).with(/private/)
  end

  it 'does not let a failing observer change the outcome' do
    subscriber = ActiveSupport::Notifications.subscribe('event_rejected.pervoka_achievement') { raise 'observer' }
    expect(emit({})).to be(false)
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  it 'isolates one failing definition from the others' do
    define(:broken)
    define(:healthy)
    allow(AchievementSetting).to receive(:enabled?).and_wrap_original do |original, item|
      raise 'synthetic' if item.name == 'sample_plugin:broken'

      original.call(item)
    end
    emit
    expect(user.achievements.pluck(:type)).to include('sample_plugin:healthy')
    expect(reports.last.last).to eq(event_name: event, achievement_key: 'sample_plugin:broken',
                                    reason: 'delivery_failed')
  end

  it 'rolls the receipt and progress back with a failed award, so a repeat still awards' do
    define(:review, target_count: 1)
    allow(Achievement).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, 'synthetic')
    emit(dedup_key: 'mr-1')
    expect(reports.last.last).to include(achievement_key: 'sample_plugin:review', reason: 'delivery_failed')
    expect([AchievementEventReceipt.count, AchievementProgress.where(user_id: user.id).count]).to eq([0, 0])

    allow(Achievement).to receive(:create!).and_call_original
    2.times { emit(dedup_key: 'mr-1') }
    expect(user.achievements.where(type: 'sample_plugin:review').count).to eq(1)
    expect(AchievementProgress.find_by(user_id: user.id).current_count).to eq(1)
  end

  it 'reports a type that is not adopted, and changes nothing' do
    definition = define(:review, target_count: 5, replaces: 'LegacyReviewAchievement')
    emit
    expect(reasons).to eq(%w[identity_unbound])
    expect(AchievementProgress.where(achievement_type: definition.stored_type)).to be_empty
  end

  it 'continues the stored progress and settings of an adopted type' do
    define(:review, target_count: 6, replaces: 'LegacyReviewAchievement')
    api.adopt_type!('sample_plugin:review', 'LegacyReviewAchievement')
    AchievementProgress.create!(user: user, achievement_type: 'LegacyReviewAchievement', current_count: 4)
    setting = AchievementSetting.create!(achievement_type: 'LegacyReviewAchievement', enabled: false, custom_points: 44)
    2.times { emit }
    stored = AchievementProgress.find_by!(user_id: user.id, achievement_type: 'LegacyReviewAchievement')
    expect(stored.current_count).to eq(4)
    expect(stored.target_count).to eq(6)
    setting.update!(enabled: true)
    2.times { emit }
    expect(stored.reload.current_count).to eq(6)
    expect(user.achievements.where(type: 'LegacyReviewAchievement').count).to eq(1)
    expect(user.achievement_score).to eq(44)
  end

  describe 'packets in the queue' do
    let(:packet) do
      { 'actor_id' => user.id, 'subject_id' => 1, 'occurred_at' => Time.current.utc.iso8601(6), 'schema_version' => 4,
        'event_id' => SecureRandom.uuid, 'plugin_definitions' => ['sample_plugin:approved'] }
    end

    it 'never awards a plugin definition from a core packet that predates it' do
      define(:approved, event: 'issue.closed')
      [2, 3, 4, 5].each do |version|
        job.perform_now('issue.closed', packet.except('plugin_definitions').merge('schema_version' => version))
      end
      job.perform_now('issue.closed', packet.merge('plugin_definitions' => ['sample_plugin:another']))
      job.perform_now('issue.closed', packet.merge('schema_version' => 3))
      expect(user.achievements.where(type: 'sample_plugin:approved')).to be_empty
      job.perform_now('issue.closed', packet)
      expect(user.achievements.where(type: 'sample_plugin:approved').count).to eq(1)
    end

    it 'selects no user for a core packet whose actor is not one ID' do
      define(:approved, event: 'issue.closed')
      others = [[user.id], [1, user.id], user.id.to_s, "#{user.id}abc", user.id + 0.5, true, { 'id' => user.id }, nil]
      others.each { |actor| job.perform_now('issue.closed', packet.merge('actor_id' => actor)) }
      expect(Achievement.where(type: 'sample_plugin:approved')).to be_empty
      expect(reasons).to eq(['invalid_schema'] * (others.size - 1)) # Without any actor there is nothing to do.
      job.perform_now('issue.closed', packet)
      expect(Achievement.where(type: 'sample_plugin:approved').pluck(:user_id)).to eq([user.id])
    end

    it 'awards nothing and raises nothing for a core packet with a broken event ID or time' do
      define(:approved, event: 'issue.closed')
      id, time = packet.values_at('event_id', 'occurred_at')
      broken = [id.encode('UTF-16LE'), id.dup.force_encoding('UTF-7'), "\xFF" * 36, "#{id}\n", [id], nil].map { |value| { 'event_id' => value } }
      broken += [time.encode('UTF-16LE'), '2026-12-31'.encode('UTF-16LE'), time.dup.force_encoding('UTF-7'), "\xFF" * 20, [time], nil].map do |value|
        { 'occurred_at' => value }
      end
      broken.each { |change| expect { job.perform_now('issue.closed', packet.merge(change)) }.not_to raise_error }
      expect(user.achievements.where(type: 'sample_plugin:approved')).to be_empty
      job.perform_now('issue.closed', packet)
      expect(user.achievements.where(type: 'sample_plugin:approved').count).to eq(1)
    end

    it 'validates a plugin packet again in the worker' do
      define(:approved)
      damaged = [facts.except('note'), facts.merge('x' => 1)]
      damaged += [{ 'event_id' => 'x' }, { 'occurred_at' => nil }, { 'subject_id' => 'x' }, { 'actor_id' => user.id.to_s },
                  { 'plugin_definitions' => nil }, { 'plugin_definitions' => 'sample_plugin:approved' },
                  { 'plugin_definitions' => ['sample_plugin:approved', 'Other'] },
                  { 'plugin_definitions' => ["sample_plugin:\xFF"] }, { 'actor_id' => [user.id] },
                  { 'plugin_definitions' => ['sample_plugin:approved'] * 51 }].map { |change| facts.merge(change) }
      damaged.each { |values| job.perform_now(event, packet.merge(values)) }
      expect(reasons).to eq(['invalid_schema'] * damaged.size)
      job.perform_now('sample_plugin.removed.event', packet)
      expect(reasons.last).to eq('unknown_event')
      expect(user.achievements.where(type: 'sample_plugin:approved')).to be_empty
    end

    # Runs the emitted packets later, as a slow queue would.
    def hold
      held = []
      allow(job).to receive(:perform_later) { |name, value| held << [name, JSON.parse(JSON.generate(value))] }
      yield
      allow(job).to receive(:perform_later) { |name, value| job.perform_now(name, value) || true }
      held
    end

    def progress_of(type)
      AchievementProgress.find_by(user_id: user.id, achievement_type: type)&.current_count
    end

    ['sample_plugin.review.completed', 'wiki.updated'].each do |name|
      it "never counts a late #{name} again after its former 1.x type was adopted" do
        # The former class had counted this event before the upgrade.
        AchievementProgress.create!(user: user, achievement_type: 'LegacyReviewAchievement', current_count: 1)
        definition = define(:review, event: name, target_count: 5, replaces: 'LegacyReviewAchievement')
        late = hold do
          Achievement.transaction do
            name == event ? api.emit(name, user: user, subject_id: 1, facts: facts) : PervokaAchievement::DomainEvents.capture(user, name, user.id)
          end
        end
        expect(late.first.last['plugin_definitions']).to eq([])

        api.adopt_type!('sample_plugin:review', 'LegacyReviewAchievement')
        expect(PervokaAchievement::PluginDefinitions.inactive_reason(definition)).to be_nil
        late.each { |packet_name, value| job.perform_now(packet_name, value) }
        expect(progress_of('LegacyReviewAchievement')).to eq(1)
      end
    end

    it 'does not count an event from before the type was adopted' do
      define(:review, target_count: 5, replaces: 'LegacyReviewAchievement')
      late = hold { emit }
      api.adopt_type!('sample_plugin:review', 'LegacyReviewAchievement')
      late.each { |name, value| job.perform_now(name, value) }
      expect(progress_of('LegacyReviewAchievement')).to be_nil
      emit
      expect(progress_of('LegacyReviewAchievement')).to eq(1)
    end

    it 'counts an event only if the achievement is enabled both when it happens and in the worker' do
      define(:review, target_count: 5)
      setting = AchievementSetting.create!(achievement_type: 'sample_plugin:review', enabled: false)
      while_disabled = hold { emit }
      setting.update!(enabled: true)
      while_enabled = hold { emit }
      while_disabled.each { |name, value| job.perform_now(name, value) }
      expect(progress(:review)).to be_nil

      setting.update!(enabled: false)
      while_enabled.each { |name, value| job.perform_now(name, value) }
      expect(progress(:review)).to be_nil
      setting.update!(enabled: true)
      while_enabled.each { |name, value| job.perform_now(name, value) }
      expect(progress(:review)).to eq(1)
    end

    # A real failed statement: on PostgreSQL it aborts everything up to the
    # nearest savepoint, which a stubbed exception would not show.
    [true, false].each do |listed|
      it "isolates a failed identity query of a #{listed ? 'listed' : 'merely declared'} definition from all other awards" do
        define(:adopted, event: 'journal.created', replaces: 'LegacyReviewAchievement')
        define(:healthy, event: 'journal.created')
        rule = CustomAchievementRule.create!(title: 'Synthetic', description: 'Isolation', event_name: 'journal.created',
                                             condition_json: { always: true }.to_json, enabled: true)
        allow(AchievementIdentity).to receive(:bindings) do
          ActiveRecord::Base.connection.select_values('SELECT missing_column FROM achievement_identities')
        end
        keys = ['sample_plugin:healthy']
        keys.unshift('sample_plugin:adopted') if listed
        Achievement.where(user_id: user.id).delete_all

        job.perform_now('journal.created', packet.merge('plugin_definitions' => keys, 'notes_present' => true, 'notes_length' => 5))

        expect(user.achievements.where(custom_achievement_rule_id: nil).pluck(:type))
          .to match_array(%w[FirstCommentAchievement sample_plugin:healthy])
        expect(user.achievements.where(custom_achievement_rule_id: rule.id).count).to eq(1)
        expect(reports.map { |_, payload| payload.values_at(:achievement_key, :reason) }).to eq([%w[sample_plugin:adopted delivery_failed]])
      end
    end

    it 'still hands a deadlock during the identity query to the retry of the job' do
      define(:adopted, replaces: 'LegacyReviewAchievement')
      allow(AchievementIdentity).to receive(:bindings).and_raise(ActiveRecord::Deadlocked)
      expect { job.new.perform(event, packet.merge(facts).merge('plugin_definitions' => ['sample_plugin:adopted'])) }
        .to raise_error(ActiveRecord::Deadlocked)
      expect(reports).to be_empty
    end

    it 'keeps the other awards of a core event when the definition lookup fails' do
      define(:approved, event: 'wiki.updated')
      allow(PervokaAchievement::PluginDefinitions).to receive(:effective_keys).and_raise(ActiveRecord::StatementInvalid)
      late = hold { Achievement.transaction { PervokaAchievement::DomainEvents.capture(user, 'wiki.updated', user.id) } }
      expect(late.first.last['plugin_definitions']).to eq([])
      expect(api.emit(event, user: user, subject_id: 1, facts: facts)).to be(false)
    end

    it 'leaves core packets unchanged when no plugin definition uses the event' do
      define(:approved)
      captured = nil
      allow(job).to receive(:perform_later) { |_, value| captured = value }
      Achievement.transaction { PervokaAchievement::DomainEvents.capture(user, 'wiki.updated', user.id) }
      expect(captured.keys).to match_array(%w[actor_id subject_id occurred_at schema_version event_id])
    end
  end
end
