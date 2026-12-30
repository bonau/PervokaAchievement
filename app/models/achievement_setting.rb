class AchievementSetting < ActiveRecord::Base
  include ActionView::Helpers::SanitizeHelper

  validates :achievement_type, presence: true, uniqueness: true
  validates :enabled, inclusion: { in: [true, false] }

  before_validation :sanitize_custom_text

  def self.for(definition)
    find_or_initialize_by(achievement_type: definition.name)
  end

  def self.enabled?(definition)
    setting = find_by(achievement_type: definition.name)
    setting.nil? || setting.enabled?
  end

  def display_text(field, locale_key)
    custom = send("custom_#{field}")
    custom.present? ? PervokaAchievement::DisplayText.plain(custom) : I18n.t(locale_key)
  end

  private

  def sanitize_custom_text
    %i[custom_title custom_description custom_quote].each do |attr|
      next unless new_record? || will_save_change_to_attribute?(attr)

      value = send(attr)
      send(:"#{attr}=", strip_tags(value)) if value.present?
    end
  end
end
