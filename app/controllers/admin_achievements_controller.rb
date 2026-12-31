class AdminAchievementsController < ApplicationController
  around_action do |_controller, action|
    PervokaAchievement::PluginDefinitions.with_binding_snapshot { action.call }
  end

  # Explicitly retain Redmine's default browser-session forgery protection.
  protect_from_forgery with: :exception, prepend: true
  before_action :require_admin

  layout 'admin'

  class InvalidSettings < StandardError; end

  def index
    @definitions = Achievement.available_definitions
    @undefined_types = Achievement.undefined_types
    @inactive_definitions = PervokaAchievement::PluginDefinitions.inactive
    @settings = AchievementSetting.all.index_by(&:achievement_type)
  end

  def bulk_update
    definitions = Achievement.available_definitions.index_by(&:name)
    submitted = params[:settings]
    raise InvalidSettings unless submitted.is_a?(ActionController::Parameters)

    AchievementSetting.transaction(requires_new: true) do
      submitted.each do |achievement_type, attrs|
        raise InvalidSettings unless definitions.key?(achievement_type) && attrs.is_a?(ActionController::Parameters)
        raise InvalidSettings unless %w[0 1].include?(attrs[:enabled])
        fields = %i[custom_points custom_title custom_description custom_quote]
        raise InvalidSettings unless fields.all? { |field| !attrs.key?(field) || attrs[field].is_a?(String) }

        setting = AchievementSetting.for_type(achievement_type) || AchievementSetting.new(achievement_type: achievement_type)
        updates = { enabled: attrs[:enabled] == '1' }
        if attrs.key?(:custom_points)
          points = attrs[:custom_points].presence
          unless setting.persisted? && points == setting.custom_points&.to_s
            raise InvalidSettings if points && (!/\A[0-9]{1,10}\z/.match?(points) || points.to_i > 2_147_483_647)
            updates[:custom_points] = points&.to_i
          end
        end
        %i[custom_title custom_description custom_quote].each do |field|
          next unless attrs.key?(field)
          value = attrs[field]
          next if setting.persisted? && PervokaAchievement::DisplayText.unchanged?(setting[field], value)

          updates[field] = value.presence
        end
        if setting.new_record? && (other = AchievementSetting.find_by(achievement_type: achievement_type))
          # A case-insensitive unique index may already hold an archived spelling.
          next if updates[:enabled] && updates.except(:enabled).values.none?

          other.achievement_type = achievement_type
          setting = other
        end
        setting.update!(updates)
      end
    end
    flash.delete(:error)
    flash[:notice] = l(:notice_successful_update)
    redirect_to admin_achievements_path
  rescue InvalidSettings, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique,
         ActiveRecord::RangeError, ActiveRecord::ValueTooLong
    flash.delete(:notice)
    flash[:error] = l(:text_achievement_settings_invalid)
    redirect_to admin_achievements_path
  end
end
