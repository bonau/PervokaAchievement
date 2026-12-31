require 'json'

module PervokaAchievement
  # Data definitions owned by other installed plugins. This is a contract with
  # trusted plugin code, not a sandbox: checking the plugin id prevents name
  # collisions, it does not authenticate the caller. No class, callback, SQL or
  # method path is accepted; conditions use the closed RuleExpression.
  module PluginDefinitions
    MAX_NAME_BYTES = 100
    MAX_FIELDS = 32
    MAX_EVENTS_PER_PLUGIN = 50
    MAX_ACHIEVEMENTS_PER_PLUGIN = 200
    MAX_ACHIEVEMENTS_PER_EVENT = 50
    MAX_TARGET = 1_000_000_000
    MAX_POINTS = 1_000_000
    MAX_TAGS = 10
    # No consecutive underscores: the "__" in a parameter name stays unambiguous.
    SLUG = /[a-z][a-z0-9]*(?:_[a-z0-9]+)*/
    EVENT_NAME = /\A(#{SLUG})(?:\.#{SLUG}){2,4}\z/
    ACHIEVEMENT_KEY = /\A(#{SLUG}):(#{SLUG})\z/
    FIELD_NAME = /\A#{SLUG}\z/
    LEGACY_TYPE = /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/
    BINDING_SCOPE = :pervoka_achievement_binding_scope
    RESERVED_FIELDS = %w[actor_id subject_id event_id occurred_at schema_version plugin_definitions].freeze

    class EventDefinition
      attr_reader :name, :plugin_id, :fields

      def initialize(name:, plugin_id:, fields:)
        @name = name
        @plugin_id = plugin_id
        @fields = fields
        freeze
      end

      def ==(other)
        other.is_a?(EventDefinition) && name == other.name && fields == other.fields
      end
      alias eql? ==

      def hash
        [name, fields].hash
      end
    end

    # Presents the same reading interface as a built-in definition, so pages,
    # REST, mail and scores need no second code path.
    class AchievementDefinition
      include DataDefinition

      ATTRIBUTES = [:key, :plugin_id, :event_name, :condition_json, :target_count, :increment_field,
                    :category, :tier, :points, :tags, :replaces].freeze
      attr_reader(*ATTRIBUTES)

      def initialize(**attributes)
        ATTRIBUTES.each { |attribute| instance_variable_set(:"@#{attribute}", attributes.fetch(attribute)) }
        freeze
      end

      # The persisted identity: awards, settings, progress and REST all use it.
      def stored_type
        replaces || key
      end
      alias name stored_type

      def parameter_name
        replaces ? replaces.underscore : key.sub(':', '__')
      end

      def icon_name
        replaces ? parameter_name.chomp('_achievement') : 'custom_rule'
      end

      def external?
        true
      end

      def expression
        RuleExpression.new(event_name, condition_json)
      end

      def attributes
        ATTRIBUTES.to_h { |attribute| [attribute, public_send(attribute)] }
      end

      def ==(other)
        other.is_a?(AchievementDefinition) && attributes == other.attributes
      end
      alias eql? ==

      def hash
        key.hash
      end
    end

    class << self
      # Lazy request/job-local snapshot. Read inside the caller's savepoint;
      # a failed lookup is never cached, and no snapshot leaks across requests.
      def with_binding_snapshot
        return yield if Thread.current[BINDING_SCOPE]

        Thread.current[BINDING_SCOPE] = {}
        begin
          yield
        ensure
          Thread.current[BINDING_SCOPE] = nil
        end
      end

      def bindings
        scope = Thread.current[BINDING_SCOPE]
        return AchievementIdentity.bindings unless scope

        scope[:bindings] ||= AchievementIdentity.bindings.freeze
      end

      def invalidate_binding_snapshot!
        Thread.current[BINDING_SCOPE]&.delete(:bindings)
      end

      def events
        @events ||= {}.freeze
      end

      def achievements
        @achievements ||= {}.freeze
      end

      def define_event(name, fields:)
        plugin_id = owner!(name, EVENT_NAME, 'event name')
        definition = EventDefinition.new(name: name.dup.freeze, plugin_id: plugin_id, fields: event_fields!(fields))
        existing = events[definition.name]
        return existing if existing == definition

        invalid!("event #{name} is already defined differently") if existing
        limit!(events.values.count { |event| event.plugin_id == plugin_id }, MAX_EVENTS_PER_PLUGIN, 'events per plugin')
        @events = events.merge(definition.name => definition).freeze
        definition
      end

      def define_achievement(key, event:, condition:, **options)
        definition = build_achievement(key, event, condition, **options)
        existing = achievements[definition.key]
        return existing if existing == definition

        invalid!("achievement #{key} is already defined differently") if existing
        ensure_unclaimed!(definition)
        check_achievement_limits!(definition)
        @achievements = achievements.merge(definition.key => definition).freeze
        definition
      end

      def event(name)
        events[name]
      end

      def achievement(key)
        achievements[key.to_s]
      end

      def for_event(name)
        achievements.values.select { |definition| definition.event_name == name }
      end

      # Keys that can award for an event happening now. Runs in the transaction
      # of the source record: the savepoint keeps a failed lookup, for example
      # before the migration, from breaking that transaction.
      def effective_keys(event_name)
        declared = for_event(event_name)
        return [] if declared.empty?

        with_binding_snapshot do
          Achievement.transaction(requires_new: true) do
            disabled = AchievementSetting.where(achievement_type: declared.map(&:stored_type), enabled: false)
                                         .pluck(:achievement_type)
            declared.reject { |definition| disabled.include?(definition.stored_type) || inactive_reason(definition) }
                    .map(&:key)
          end
        end
      end

      # An adopted type needs its persisted ownership record.
      def inactive_reason(definition)
        return unless definition.replaces

        'identity_unbound' unless bindings[definition.key] == definition.replaces
      end

      def active
        achievements.values.reject { |definition| inactive_reason(definition) }
      end

      def inactive
        achievements.values.filter_map do |definition|
          reason = inactive_reason(definition)
          [definition, reason] if reason
        end
      end

      def active_for_type(type)
        definition = achievements.values.find { |candidate| candidate.stored_type == type }
        definition unless definition.nil? || inactive_reason(definition)
      end

      # Never raises. Matching a pattern fails with an exception for a broken
      # string and for an encoding that is not compatible with ASCII.
      def name_matches?(name, pattern)
        name.is_a?(String) && name.bytesize <= MAX_NAME_BYTES && name.ascii_only? && pattern.match?(name)
      end

      def owner!(name, pattern, label)
        invalid!("invalid #{label}") unless name_matches?(name, pattern)
        match = pattern.match(name)
        plugin_id = match[1]
        invalid!("plugin #{plugin_id} is not installed") unless Redmine::Plugin.installed?(plugin_id)
        plugin_id.freeze
      end

      def legacy_type!(type)
        invalid!('invalid legacy achievement type') unless name_matches?(type, LEGACY_TYPE)
        reserved = BuiltinRules::BY_TYPE.keys + ['Achievement']
        invalid!('built-in types cannot be replaced') if reserved.any? { |name| name.casecmp?(type) }
        type.dup.freeze
      end

      def reset!
        @events = {}.freeze
        @achievements = {}.freeze
      end

      private

      def invalid!(message)
        raise ArgumentError, message
      end

      def limit!(current, maximum, label)
        invalid!("too many #{label} (maximum #{maximum})") if current >= maximum
      end

      def event_fields!(fields)
        invalid!('fields must be a hash') unless fields.is_a?(Hash)
        result = fields.to_h { |name, type| [name.to_s, type.to_s] }
        invalid!('duplicate or too many fields') if result.size != fields.size || result.size > MAX_FIELDS
        result.each do |name, type|
          allowed = name_matches?(name, FIELD_NAME) && !RESERVED_FIELDS.include?(name)
          invalid!('invalid or reserved field name') unless allowed
          invalid!("unknown type for field #{name}") unless RuleCatalog::OPERATORS.key?(type)
        end
        result.sort.to_h { |name, type| [name.freeze, type.freeze] }.freeze
      end

      def build_achievement(key, event, condition, target_count: nil, increment_field: nil, category: :general,
                            tier: :bronze, points: 10, tags: [], replaces: nil)
        plugin_id = owner!(key, ACHIEVEMENT_KEY, 'achievement key')
        event_name = event.respond_to?(:name) ? event.name : event
        ensure_usable_event!(event_name, plugin_id)
        AchievementDefinition.new(
          key: key.dup.freeze, plugin_id: plugin_id, event_name: event_name.dup.freeze,
          condition_json: condition_json!(event_name, condition),
          target_count: optional_integer!(target_count, 1..MAX_TARGET, 'target_count'),
          increment_field: increment_field!(increment_field, event_name, target_count),
          category: choice!(category, Achievement::CATEGORIES, 'category'),
          tier: choice!(tier, Achievement::TIERS, 'tier'),
          points: optional_integer!(points, 0..MAX_POINTS, 'points') || invalid!('points are required'),
          tags: tags!(tags), replaces: replaces && legacy_type!(replaces)
        )
      end

      def ensure_usable_event!(name, plugin_id)
        return if RuleCatalog::EVENTS.key?(name)

        definition = event(name)
        invalid!('define the event before its achievements') unless definition
        invalid!('an achievement cannot use another plugin\'s event') unless definition.plugin_id == plugin_id
      end

      def condition_json!(event_name, condition)
        invalid!('condition must be a hash') unless condition.is_a?(Hash)
        json = JSON.generate(canonical(JSON.parse(JSON.generate(condition), max_nesting: 20)))
        RuleExpression.new(event_name, json)
        json.freeze
      rescue RuleExpression::Invalid, JSON::ParserError, JSON::GeneratorError, JSON::NestingError
        invalid!('invalid condition')
      end

      def canonical(value)
        case value
        when Hash then value.sort.to_h { |key, child| [key, canonical(child)] }
        when Array then value.map { |child| canonical(child) }
        else value
        end
      end

      def optional_integer!(value, range, label)
        return if value.nil?

        invalid!("invalid #{label}") unless value.is_a?(Integer) && range.cover?(value)
        value
      end

      def increment_field!(name, event_name, target_count)
        return if name.nil?

        fields = RuleCatalog.fields_for(event_name)
        usable = fields[name.to_s] == 'number' && !RuleCatalog::COMMON_FIELDS.key?(name.to_s)
        invalid!('increment_field must be a number field of the event') unless usable
        invalid!('increment_field needs a target_count') unless target_count
        name.to_s.dup.freeze
      end

      def choice!(value, choices, label)
        choice = choices.find { |candidate| candidate.to_s == value.to_s }
        choice || invalid!("invalid #{label}")
      end

      def tags!(tags)
        invalid!('invalid tags') unless tags.is_a?(Array) && tags.size <= MAX_TAGS
        tags.map do |tag|
          invalid!('invalid tags') unless name_matches?(tag.to_s, FIELD_NAME)
          tag.to_sym
        end.freeze
      end

      def ensure_unclaimed!(definition)
        return unless definition.replaces

        claimed = achievements.values.any? { |other| other.replaces&.casecmp?(definition.replaces) }
        invalid!("#{definition.replaces} is already replaced by another definition") if claimed
      end

      def check_achievement_limits!(definition)
        owned = achievements.values.count { |other| other.plugin_id == definition.plugin_id }
        limit!(owned, MAX_ACHIEVEMENTS_PER_PLUGIN, 'achievements per plugin')
        limit!(for_event(definition.event_name).size, MAX_ACHIEVEMENTS_PER_EVENT, 'plugin achievements per event')
      end
    end
  end
end
