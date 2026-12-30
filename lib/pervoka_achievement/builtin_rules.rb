require 'json'

module PervokaAchievement
  # The built-in achievements: immutable data shipped with the plugin. Their
  # `type` is the identity that awards, settings, progress, REST and locale
  # keys have used since v1.0. It is a plain string, never the name of a class.
  module BuiltinRules
    class Definition
      include DataDefinition

      ATTRIBUTES = [:rule_key, :type, :category, :tier, :points, :tags, :event_name,
                    :condition_json, :legacy_condition_json].freeze
      attr_reader(*ATTRIBUTES)

      # The public identity stays the type. `rule_key` ("builtin:...") names the
      # rule in the manifest, the documentation and the log only.
      alias name type
      alias key type
      alias stored_type type

      def initialize(entry)
        condition = entry.fetch('condition')
        @rule_key = entry.fetch('key').freeze
        @type = entry.fetch('type').freeze
        @category = entry.fetch('category').to_sym
        @tier = entry.fetch('tier').to_sym
        @points = entry.fetch('points')
        @tags = entry.fetch('tags').map(&:to_sym).freeze
        @event_name = entry.fetch('event').freeze
        @condition_json = JSON.generate(condition).freeze
        @legacy_condition_json = JSON.generate(entry.fetch('legacy_condition', condition)).freeze
        freeze
      end

      def expression(legacy: false)
        RuleExpression.new(event_name, legacy ? legacy_condition_json : condition_json)
      end

      def target_count
        nil
      end

      def parameter_name
        type.underscore
      end

      def icon_name
        parameter_name.chomp('_achievement')
      end

      def external?
        false
      end
    end

    manifest = JSON.parse(File.read(File.expand_path('../../config/builtin_achievement_rules.json', __dir__)))
    SEEDS = manifest.map do |entry|
      Definition.new(entry).tap do |seed|
        seed.expression # Reject unsupported seeds at load, not on the first user event.
        seed.expression(legacy: true)
      end
    end.freeze
    raise 'Duplicate builtin seed identity' unless SEEDS.map(&:rule_key).uniq.size == SEEDS.size &&
                                                  SEEDS.map { |seed| seed.type.downcase }.uniq.size == SEEDS.size

    BY_EVENT = SEEDS.group_by(&:event_name).transform_values(&:freeze).freeze
    BY_TYPE = SEEDS.to_h { |seed| [seed.type, seed] }.freeze
    # The order in which pages and REST have always listed them.
    ORDERED = SEEDS.sort_by(&:type).freeze
    EMPTY = [].freeze

    def self.definitions
      ORDERED
    end

    def self.for_event(event)
      BY_EVENT.fetch(event, EMPTY)
    end

    def self.for_type(type)
      BY_TYPE[type]
    end

    # Called only with a trusted seed and the actor's row already locked.
    def self.award(seed, actor)
      return unless BY_TYPE[seed.type].equal?(seed)
      return unless AchievementSetting.enabled?(seed)
      return if Achievement.exists?(user_id: actor.id, type: seed.type)

      Achievement.create!(user: actor, type: seed.type)
    end
  end
end
