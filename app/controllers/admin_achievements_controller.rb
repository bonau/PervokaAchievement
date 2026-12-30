class AdminAchievementsController < ApplicationController
  around_action do |_controller, action|
    PervokaAchievement::PluginDefinitions.with_binding_snapshot { action.call }
  end

  # Explicitly retain Redmine's default browser-session forgery protection.
  protect_from_forgery with: :exception, prepend: true
  before_action :require_admin

  layout 'admin'

  def index
    @achievement_classes = Achievement.registered_achievements + PervokaAchievement::PluginDefinitions.active
    @inactive_definitions = PervokaAchievement::PluginDefinitions.inactive
    @settings = AchievementSetting.all.index_by(&:achievement_type)
  end

  def bulk_update
    params[:settings]&.each do |achievement_type, attrs|
      setting = AchievementSetting.find_or_initialize_by(
        achievement_type: achievement_type
      )
      updates = {
        enabled: attrs[:enabled] == '1',
        custom_points: attrs[:custom_points].presence&.to_i
      }
      %i[custom_title custom_description custom_quote].each do |field|
        submitted = attrs[field]
        next if setting.persisted? && PervokaAchievement::DisplayText.unchanged?(setting[field], submitted)

        updates[field] = submitted.presence
      end
      setting.update(updates)
    end
    flash[:notice] = l(:notice_successful_update)
    redirect_to admin_achievements_path
  end
end
