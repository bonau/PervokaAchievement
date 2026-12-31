module PervokaAchievement
  module Patches
    module UserPatch
      extend ActiveSupport::Concern

      prepended do
        has_many :achievements
      end

      # @param achievement [String, CustomAchievementRule, #name] a stored type,
      #   a custom rule or a definition
      def awarded?(achievement)
        if achievement.is_a?(CustomAchievementRule)
          # Without an ID the query would find every award that has no rule.
          achievement.persisted? && achievements.where(custom_achievement_rule_id: achievement.id).exists?
        else
          type = achievement.respond_to?(:name) ? achievement.name : achievement.to_s
          Achievement.awarded?(id, type)
        end
      end

      # Removed in v2.0: awards nothing.
      def award(*, **)
        LegacyInterface.ignored('User#award')
      end

      def achievement_score
        settings_cache = AchievementSetting.all.index_by(&:achievement_type)
        Achievement.known_score(Achievement.where(user_id: id).includes(:custom_achievement_rule), settings_cache)
      end
    end
  end
end
