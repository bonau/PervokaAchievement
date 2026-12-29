module PervokaAchievement
  module Patches
    module UserPatch
      extend ActiveSupport::Concern

      prepended do
        has_many :achievements
      end

      def awarded?(achievement)
        if achievement.is_a?(CustomAchievementRule)
          achievements.where(custom_achievement_rule_id: achievement.id).exists?
        else
          achievements.where(type: achievement.to_s).exists?
        end
      end

      def award(achievement)
        return achievement.create(user: self) if achievement == Achievement

        Achievement.with_actor_lock(self) do
          next if achievements.where(type: achievement.sti_name).lock.exists?

          achievement.create!(user: self)
        end
      end

      def achievement_score
        settings_cache = AchievementSetting.all.index_by(&:achievement_type)
        Achievement.known_score(Achievement.where(user_id: id).includes(:custom_achievement_rule), settings_cache)
      end
    end
  end
end
