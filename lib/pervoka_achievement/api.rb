module PervokaAchievement
  # Public API for external plugins to integrate with the achievement system.
  #
  # == Achievements
  #
  # Declare them as data with define_event and define_achievement, and report
  # what happened with emit; see docs/API.md. The 1.x interface (classes,
  # register_achievement, award, increment_progress) was removed in v2.0; see
  # docs/V2_MIGRATION.md.
  #
  # == Event hooks
  #
  #   PervokaAchievement::Api.on(:achievement_unlocked) do |payload|
  #     # payload[:user], payload[:achievement], payload[:achievement_key],
  #     # payload[:achievement_definition]
  #   end
  #
  module Api
    class << self
      # Event subscribers. Maps event_name -> Array of Proc.
      def event_subscribers
        @event_subscribers ||= Hash.new { |h, k| h[k] = [] }
      end

      # Removed in v2.0. Fails when the calling plugin loads.
      def register_achievement(*, **)
        LegacyInterface.removed!('PervokaAchievement::Api.register_achievement')
      end

      # Declare a committed event of your plugin and its typed scalar fields.
      #
      # @param name [String] '<plugin id>.<subject>.<verb>'
      # @param fields [Hash] field name => 'number', 'string' or 'boolean'
      # @return [PluginDefinitions::EventDefinition] frozen
      def define_event(name, fields: {})
        PluginDefinitions.define_event(name, fields: fields)
      end

      # Define an achievement as data. See docs/API.md for every option.
      #
      # @param key [String] '<plugin id>:<name>', permanent
      # @return [PluginDefinitions::AchievementDefinition] frozen, not a Class
      def define_achievement(key, event:, condition:, **options)
        PluginDefinitions.define_achievement(key, event: event, condition: condition, **options)
      end

      # @return [PluginDefinitions::AchievementDefinition, nil]
      def definition(key)
        PluginDefinitions.achievement(key)
      end

      # Publish an event that define_event declared. Delivery happens after the
      # outermost commit on Redmine's main connection.
      #
      # @return [Boolean] true when accepted for delivery, not when awarded
      def emit(event_name, user:, subject_id:, facts: {}, dedup_key: nil)
        PluginEvents.emit(event_name, user: user, subject_id: subject_id, facts: facts, dedup_key: dedup_key)
      end

      # Bind an existing 1.x achievement type to a definition key, once and for
      # good. Call it only from a migration of the plugin that owned the type.
      #
      # @return [AchievementIdentity]
      def adopt_type!(key, legacy_type)
        PluginDefinitions.owner!(key, PluginDefinitions::ACHIEVEMENT_KEY, 'achievement key')
        type = PluginDefinitions.legacy_type!(legacy_type)
        result = AchievementIdentity.adopt!(key, type)
        PluginDefinitions.invalidate_binding_snapshot!
        result
      end

      # Removed in v2.0. These calls award nothing and never fail, because they
      # run while a user saves something. See LegacyInterface.
      def award(*, **)
        LegacyInterface.ignored('Api.award')
      end

      def increment_progress(*, **)
        LegacyInterface.ignored('Api.increment_progress')
      end

      def registered?(*)
        LegacyInterface.ignored('Api.registered?', false)
      end

      def registered_keys
        LegacyInterface.ignored('Api.registered_keys', [])
      end

      # Subscribe to an achievement system event.
      #
      # Supported events:
      #   :achievement_unlocked — fired after the award transaction commits
      #     payload: { user:, achievement:, achievement_key:, achievement_definition: }
      #
      # @param event_name [Symbol]
      # @yield [Hash] event payload
      def on(event_name, &block)
        event_subscribers[event_name.to_sym] << block
      end

      # Fire an event to all subscribers. Called internally by the achievement system.
      #
      # @param event_name [Symbol]
      # @param payload [Hash]
      def fire_event(event_name, payload = {})
        event_subscribers[event_name.to_sym].each do |handler|
          handler.call(payload)
        rescue => e
          Rails.logger.error "[PervokaAchievement] Event handler error for #{event_name} (#{e.class})"
        end
      end

      # Reset the API state (primarily for testing).
      def reset!
        PluginDefinitions.reset!
        LegacyInterface.reset!
        @event_subscribers = Hash.new { |h, k| h[k] = [] }
      end
    end
  end
end
