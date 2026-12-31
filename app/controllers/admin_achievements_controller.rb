class AdminAchievementsController < ApplicationController
  around_action do |_controller, action|
    PervokaAchievement::PluginDefinitions.with_binding_snapshot { action.call }
  end

  # Explicitly retain Redmine's default browser-session forgery protection.
  protect_from_forgery with: :exception, prepend: true
  before_action :require_admin

  layout 'admin'

  def index
    @definitions = Achievement.available_definitions
    @undefined_types = Achievement.undefined_types
    @inactive_definitions = PervokaAchievement::PluginDefinitions.inactive
    @settings = AchievementSetting.all.index_by(&:achievement_type)
  end

  def bulk_update
    params[:settings]&.each do |achievement_type, attrs|
      setting = AchievementSetting.for_type(achievement_type) || AchievementSetting.new(achievement_type: achievement_type)
      updates = {
        enabled: attrs[:enabled] == '1',
        custom_points: attrs[:custom_points].presence&.to_i
      }
      %i[custom_title custom_description custom_quote].each do |field|
        submitted = attrs[field]
        next if setting.persisted? && PervokaAchievement::DisplayText.unchanged?(setting[field], submitted)

        updates[field] = submitted.presence
      end
      if setting.new_record? && (other = AchievementSetting.find_by(achievement_type: achievement_type))
        # On MySQL the unique index has room for one spelling only. Leave an old
        # one alone unless the administrator really sets something here.
        next if updates[:enabled] && updates.except(:enabled).values.none?

        other.achievement_type = achievement_type
        setting = other
      end
      setting.update(updates)
    end
    flash[:notice] = l(:notice_successful_update)
    redirect_to admin_achievements_path
  end
end
