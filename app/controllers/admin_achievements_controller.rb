class AdminAchievementsController < ApplicationController
  around_action do |_controller, action|
    PervokaAchievement::PluginDefinitions.with_binding_snapshot { action.call }
  end

  # Explicitly retain Redmine's default browser-session forgery protection.
  protect_from_forgery with: :exception, prepend: true
  before_action :require_admin

  layout 'admin'

  class InvalidSettings < StandardError
    attr_reader :achievement_type, :field

    def initialize(achievement_type = nil, field = nil)
      @achievement_type = achievement_type
      @field = field
      super()
    end
  end

  TEXT_FIELDS = %i[custom_title custom_description custom_quote].freeze
  FIELD_LABELS = {
    enabled: :field_enabled,
    custom_points: :label_achievement_points,
    custom_title: :label_achievement_custom_title,
    custom_description: :label_achievement_custom_description,
    custom_quote: :label_achievement_custom_quote
  }.freeze
  # Do not reflect an unbounded or non-scalar request back to the browser.
  MAX_RETAINED_TEXT = 4096

  def index
    load_index
  end

  def bulk_update
    definitions = Achievement.available_definitions.index_by(&:name)
    submitted = params[:settings]
    raise InvalidSettings unless submitted.is_a?(ActionController::Parameters)

    AchievementSetting.transaction(requires_new: true) do
      submitted.each do |achievement_type, attrs|
        raise InvalidSettings.new(achievement_type) unless definitions.key?(achievement_type) && attrs.is_a?(ActionController::Parameters)

        update_setting!(achievement_type, attrs)
      end
    end
    flash.delete(:error)
    flash[:notice] = l(:notice_successful_update)
    redirect_to admin_achievements_path
  rescue InvalidSettings => error
    load_index
    @submitted_values = retained_values(submitted, definitions)
    @invalid_type = error.achievement_type if definitions.key?(error.achievement_type)
    @invalid_field = error.field
    definition = definitions[error.achievement_type]
    achievement = definition ? l(definition.locale_prefix(:title)) : l(:label_achievement_unknown_setting)
    field = l(FIELD_LABELS.fetch(error.field, :label_achievement_name))
    flash.delete(:notice)
    flash.now[:error] = l(:text_achievement_settings_invalid_field, achievement: achievement, field: field)
    render :index, status: :unprocessable_entity
  end

  private

  def load_index
    @definitions = Achievement.available_definitions
    @undefined_types = Achievement.undefined_types
    @inactive_definitions = PervokaAchievement::PluginDefinitions.inactive
    @settings = AchievementSetting.all.index_by(&:achievement_type)
  end

  def retained_values(submitted, definitions)
    return {} unless submitted.is_a?(ActionController::Parameters)

    retained = {}
    submitted.each do |type, attrs|
      next unless definitions.key?(type) && attrs.is_a?(ActionController::Parameters)

      retained[type] = {}
      FIELD_LABELS.each_key do |field|
        value = attrs[field]
        next unless value.is_a?(String) && value.valid_encoding? && value.bytesize <= MAX_RETAINED_TEXT
        next if field == :enabled && !%w[0 1].include?(value)

        retained[type][field] = value
      end
    end
    retained
  end

  def update_setting!(achievement_type, attrs)
    raise InvalidSettings.new(achievement_type, :enabled) unless %w[0 1].include?(attrs[:enabled])
    (TEXT_FIELDS + [:custom_points]).each do |field|
      raise InvalidSettings.new(achievement_type, field) if attrs.key?(field) && !attrs[field].is_a?(String)
    end

    setting = AchievementSetting.for_type(achievement_type) || AchievementSetting.new(achievement_type: achievement_type)
    updates = { enabled: attrs[:enabled] == '1' }
    if attrs.key?(:custom_points)
      points = attrs[:custom_points].presence
      unless setting.persisted? && points == setting.custom_points&.to_s
        if points && (!/\A[0-9]{1,10}\z/.match?(points) || points.to_i > 2_147_483_647)
          raise InvalidSettings.new(achievement_type, :custom_points)
        end
        updates[:custom_points] = points&.to_i
      end
    end
    TEXT_FIELDS.each do |field|
      next unless attrs.key?(field)
      value = attrs[field]
      next if setting.persisted? && PervokaAchievement::DisplayText.unchanged?(setting[field], value)

      updates[field] = value.presence
    end
    if setting.new_record? && (other = AchievementSetting.find_by(achievement_type: achievement_type))
      # A case-insensitive unique index may already hold an archived spelling.
      return if updates[:enabled] && updates.except(:enabled).values.none?

      other.achievement_type = achievement_type
      setting = other
    end
    setting.update!(updates)
  rescue ActiveRecord::RecordInvalid => error
    raise InvalidSettings.new(achievement_type, error.record.errors.attribute_names.first)
  rescue ActiveRecord::RangeError
    raise InvalidSettings.new(achievement_type, :custom_points)
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::ValueTooLong
    raise InvalidSettings.new(achievement_type)
  end
end
