require 'digest'
require 'json'

module PervokaAchievement
  # Ingress and evaluation of plugin-defined events. Reports carry only an
  # event name, an achievement key and a fixed reason code: never facts, a
  # deduplication key, a user or the text of an underlying error.
  module PluginEvents
    MAX_PAYLOAD_BYTES = 8192
    MAX_DEDUP_KEY_BYTES = 200
    MAX_CONTRIBUTION = 1_000_000
    MAX_PROGRESS = 2_147_483_647
    DEDUP_VERSION = 1

    class Rejected < StandardError
      attr_reader :reason

      def initialize(reason)
        @reason = reason
        super
      end
    end

    class << self
      # true: valid and accepted for delivery after commit (or already queued
      # when no transaction is open). It never means that an award was made.
      # false: rejected now, or not queued. A database transaction-aborting
      # failure must escape an open transaction so the owner can roll back.
      def emit(event_name, user:, subject_id:, facts: {}, dedup_key: nil)
        connection = ActiveRecord::Base.connection
        in_transaction = connection.transaction_open?
        packet = packet_for(event_name, user, subject_id, facts, dedup_key)
        event = CommittedEvent.new(event_name, packet)
        if in_transaction
          connection.add_transaction_record(event)
        elsif !event.publish
          raise Rejected, 'enqueue_failed'
        end
        true
      rescue *TransientErrors::CLASSES
        # InnoDB may have rolled back the *whole* caller transaction despite
        # the savepoint. Returning false would let later writes commit alone.
        raise if in_transaction

        report('event_rejected', event_name, 'enqueue_failed')
        false
      rescue Rejected => error
        report('event_rejected', event_name, error.reason)
        false
      rescue StandardError
        report('event_rejected', event_name, 'enqueue_failed')
        false
      end

      # Runs in DomainEventJob with the actor's row locked.
      def evaluate(event_name, actor, facts)
        keys = packet_keys(facts)
        return if keys.nil? || !actor.active? || !actor.logged?

        PluginDefinitions.for_event(event_name).each do |definition|
          evaluate_one(definition, actor, facts, listed: keys.include?(definition.key))
        end
      end

      def valid_packet?(event_name, facts)
        definition = PluginDefinitions.event(event_name)
        return false unless definition && RuleEngine.current_packet_time(facts)
        return false unless RuleCatalog.type_valid?(facts['subject_id'], 'number')
        return false unless facts['actor_id'].is_a?(Integer) && packet_keys(facts)

        plugin_facts = facts.except(*PluginDefinitions::RESERVED_FIELDS)
        valid_facts?(definition, plugin_facts) && JSON.generate(plugin_facts).bytesize <= MAX_PAYLOAD_BYTES
      rescue JSON::GeneratorError, EncodingError
        false
      end

      def report(kind, event_name, reason, achievement_key: nil)
        in_transaction = ActiveRecord::Base.connection.transaction_open?
        event_name = '(invalid)' unless known_name?(event_name)
        payload = { event_name: event_name, achievement_key: achievement_key, reason: reason }
        Rails.logger.error("PervokaAchievement #{kind} #{event_name} #{achievement_key} #{reason}".squeeze(' '))
        notify("#{kind}.pervoka_achievement", payload)
      rescue *TransientErrors::CLASSES
        # Never disguise a transaction-aborting failure as a successful report.
        # A post-commit diagnostic still cannot fail the completed request.
        raise if in_transaction

        nil
      rescue StandardError => error
        # Rails 7.2 aggregates failures from multiple instrumentation subscribers.
        # The aggregate must not disguise a deadlock/transaction rollback error.
        failure = transient_subscriber_failure(error)
        raise failure if in_transaction && failure

        nil
      end

      private

      def transient_subscriber_failure(error)
        return error if TransientErrors::CLASSES.any? { |klass| error.is_a?(klass) }
        return unless defined?(ActiveSupport::Notifications::InstrumentationSubscriberError) &&
                      error.is_a?(ActiveSupport::Notifications::InstrumentationSubscriberError)

        error.exceptions.each do |exception|
          failure = transient_subscriber_failure(exception)
          return failure if failure
        end
        nil
      end

      # A report can happen inside the caller's or the job's transaction. The
      # savepoint keeps a failed query of a subscriber from breaking it.
      def notify(name, payload)
        connection = ActiveRecord::Base.connection
        return ActiveSupport::Notifications.instrument(name, payload) unless connection.transaction_open?

        savepoint = lost = nil
        ActiveRecord::Base.transaction(requires_new: true) do
          savepoint = connection.current_transaction
          ActiveSupport::Notifications.instrument(name, payload)
          # PostgreSQL refuses this after a failed query that the subscriber
          # rescued itself, which is what makes the savepoint roll back.
          connection.execute('SELECT 1')
        ensure
          # Rails notices a deadlock itself, but forgets it when it rolls back.
          lost = savepoint&.state&.invalidated?
        end
      rescue *TransientErrors::CLASSES
        raise
      rescue StandardError => error
        raise unless lost || TransientErrors.savepoint_missing?(error, savepoint&.savepoint_name)

        # A subscriber rescued a deadlock. InnoDB has already rolled back the
        # whole transaction: what follows would be saved without the rest.
        raise ActiveRecord::Deadlocked, 'the open transaction was lost while reporting'
      end

      def known_name?(name)
        name.is_a?(String) && (RuleCatalog::EVENTS.key?(name) ||
          (name.bytesize <= PluginDefinitions::MAX_NAME_BYTES && PluginDefinitions::EVENT_NAME.match?(name)))
      end

      def packet_for(event_name, user, subject_id, facts, dedup_key)
        definition = PluginDefinitions.event(event_name) || raise(Rejected, 'unknown_event')
        raise Rejected, 'invalid_user' unless user.is_a?(User) && user.persisted? && user.logged? && user.active?
        raise Rejected, 'invalid_schema' unless RuleCatalog.type_valid?(subject_id, 'number')

        snapshot = snapshot_facts(definition, facts)
        {
          'actor_id' => user.id, 'subject_id' => subject_id, 'occurred_at' => Time.current.utc.iso8601(6),
          'schema_version' => RuleCatalog::SCHEMA_VERSION, 'event_id' => event_id(event_name, user, dedup_key),
          'plugin_definitions' => PluginDefinitions.effective_keys(event_name)
        }.merge(snapshot)
      end

      def snapshot_facts(definition, facts)
        raise Rejected, 'invalid_schema' unless facts.is_a?(Hash)

        snapshot = facts.to_h { |key, value| [key.to_s, value.is_a?(String) ? value.encode('UTF-8') : value] }
        raise Rejected, 'invalid_schema' unless snapshot.size == facts.size && valid_facts?(definition, snapshot)
        raise Rejected, 'payload_too_large' if JSON.generate(snapshot).bytesize > MAX_PAYLOAD_BYTES

        snapshot
      rescue EncodingError, JSON::GeneratorError
        raise Rejected, 'invalid_schema'
      end

      # Exact match with the declaration: nothing missing and nothing extra.
      def valid_facts?(definition, facts)
        facts.size == definition.fields.size &&
          definition.fields.all? { |name, type| facts.key?(name) && RuleCatalog.type_valid?(facts[name], type) }
      end

      # Byte-exact key, scoped to the event and the user. Not Digest::UUID: its
      # result for a custom namespace depends on the Rails version and settings.
      def event_id(event_name, user, dedup_key)
        return SecureRandom.uuid if dedup_key.nil?

        key = dedup_key.dup.force_encoding('UTF-8') if dedup_key.is_a?(String)
        valid = key && key.bytesize.between?(1, MAX_DEDUP_KEY_BYTES) && key.valid_encoding?
        raise Rejected, 'invalid_dedup_key' unless valid

        hex = Digest::SHA256.hexdigest(JSON.generate([DEDUP_VERSION, event_name, user.id, key]))
        variant = ((hex[16].hex & 0x3) | 0x8).to_s(16)
        "#{hex[0, 8]}-#{hex[8, 4]}-8#{hex[13, 3]}-#{variant}#{hex[17, 3]}-#{hex[20, 12]}"
      end

      # The definitions that could award when the event happened. The worker
      # awards only those that still can, so an event counted by a former class
      # is never counted again. nil: an older or damaged packet, no award.
      def packet_keys(facts)
        keys = facts['plugin_definitions']
        return unless keys.is_a?(Array) && [4, RuleCatalog::SCHEMA_VERSION].include?(facts['schema_version'])
        return if keys.size > PluginDefinitions::MAX_ACHIEVEMENTS_PER_EVENT

        keys if keys.all? { |key| key.is_a?(String) && PluginDefinitions::ACHIEVEMENT_KEY.match?(key) }
      end

      # One savepoint per definition around everything that reads or writes: the
      # activity lookup, receipt, progress and award. A failure in one, also a
      # failed query that would poison the whole transaction, cannot affect
      # another definition, the built-in awards or the administrator rules.
      # Reports follow outside this savepoint. A definition that the packet does
      # not list never awards; it is only checked for a reason to report.
      def evaluate_one(definition, actor, facts, listed:)
        reason = Achievement.transaction(requires_new: true) do
          PluginDefinitions.inactive_reason(definition) || (apply(definition, actor, facts) if listed)
        end
        report('event_failed', definition.event_name, reason, achievement_key: definition.key) if reason
      rescue *TransientErrors::CLASSES
        raise
      rescue StandardError
        report('event_failed', definition.event_name, 'delivery_failed', achievement_key: definition.key)
      end

      # Returns a reason code, or nil when there is nothing to report.
      def apply(definition, actor, facts)
        return unless AchievementSetting.enabled?(definition)
        return if Achievement.exists?(user_id: actor.id, type: definition.stored_type)
        return unless definition.expression.matches?(facts)

        if definition.target_count
          amount = contribution(definition, facts)
          return 'invalid_contribution' unless amount
          return unless accumulate(definition, actor, facts['event_id'], amount)
        end
        Achievement.create!(user: actor, type: definition.stored_type)
        nil
      end

      def contribution(definition, facts)
        return 1 unless definition.increment_field

        amount = facts[definition.increment_field]
        amount if amount.is_a?(Integer) && amount.between?(1, MAX_CONTRIBUTION)
      end

      def accumulate(definition, actor, event_id, amount)
        receipt = { achievement_type: definition.stored_type, user_id: actor.id, event_id: event_id }
        return false if AchievementEventReceipt.exists?(receipt)

        AchievementEventReceipt.create!(receipt)
        progress = AchievementProgress.lock.find_or_initialize_by(user_id: actor.id,
                                                                 achievement_type: definition.stored_type)
        progress.current_count = [(progress.current_count || 0) + amount, MAX_PROGRESS].min
        progress.save!
        progress.current_count >= definition.target_count
      end
    end
  end
end
