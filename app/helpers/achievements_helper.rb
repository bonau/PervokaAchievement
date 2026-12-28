module AchievementsHelper
  def achievement_icon(achievement, options = {})
    klass = Achievement.definition_for(achievement)
    size = options.delete(:size) || 32
    image_tag("achievements/#{klass.icon_name}.svg",
      width: size, height: size,
      class: "achievement_icon #{options[:class]}".strip,
      alt: achievement_text(achievement, :title),
      plugin: 'pervoka_achievement')
  end

  def achievement_text(achievement, field)
    Achievement.text_for(achievement, field, achievement_settings_cache)
  end

  private

  def achievement_settings_cache
    @achievement_settings_cache ||= AchievementSetting.all.index_by(&:achievement_type)
  end
end
