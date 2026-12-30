module PervokaAchievement
  # Shared by every definition that is data owned by code: the built-in
  # manifest and the definitions of other plugins. An including class provides
  # `name`, the persisted identity of its awards, and `points`.
  module DataDefinition
    def to_s
      name
    end

    def locale_prefix(field = nil)
      "achievement.#{parameter_name}#{".#{field}" if field}"
    end

    def effective_points(settings_cache = nil)
      setting = settings_cache ? settings_cache[name] : AchievementSetting.find_by(achievement_type: name)
      setting&.custom_points || points
    end
  end
end
