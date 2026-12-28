require 'json'

module PervokaAchievement
  # Immutable, versioned seed definitions. The legacy type is an explicit,
  # code-owned identity bridge for the existing STI/REST/setting/progress keys.
  # It is never provided by an administrator, event, or rule expression.
  module BuiltinRules
    Seed = Struct.new(:key, :legacy_type, :event_name, :condition_json, :legacy_condition_json, keyword_init: true) do
      def expression(legacy: false)
        RuleExpression.new(event_name, legacy ? legacy_condition_json : condition_json)
      end
    end

    manifest = JSON.parse(File.read(File.expand_path('../../config/builtin_achievement_rules.json', __dir__)))
    SEEDS = manifest.map do |entry|
      seed = Seed.new(key: entry.fetch('key').freeze,
                      legacy_type: entry.fetch('legacy_type').freeze,
                      event_name: entry.fetch('event').freeze,
                      condition_json: JSON.generate(entry.fetch('condition')).freeze,
                      legacy_condition_json: JSON.generate(entry.fetch('legacy_condition', entry.fetch('condition'))).freeze)
      seed.expression # Reject unsupported seeds at load, not on the first user event.
      seed.expression(legacy: true)
      seed.freeze
    end.freeze
    raise 'Duplicate builtin seed identity' unless SEEDS.map(&:key).uniq.size == SEEDS.size &&
                                                  SEEDS.map(&:legacy_type).uniq.size == SEEDS.size

    BY_EVENT = SEEDS.group_by(&:event_name).transform_values(&:freeze).freeze
    BY_TYPE = SEEDS.to_h { |seed| [seed.legacy_type, seed] }.freeze
    EMPTY = [].freeze

    def self.for_event(event)
      BY_EVENT.fetch(event, EMPTY)
    end

    def self.for_type(type)
      BY_TYPE[type]
    end

    # Called only with a trusted seed and the actor's row already locked.
    # Project back to the existing record type; do not create another identity
    # or copy/rewrite settings, progress, earned timestamps or notified_at.
    def self.award(seed, actor)
      return unless BY_TYPE[seed.legacy_type].equal?(seed)
      setting = AchievementSetting.find_by(achievement_type: seed.legacy_type)
      return if setting && !setting.enabled?
      return if Achievement.exists?(user_id: actor.id, type: seed.legacy_type)

      Achievement.create!(user: actor, type: seed.legacy_type)
    end
  end
end
