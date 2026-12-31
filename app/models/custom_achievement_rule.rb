class CustomAchievementRule < ActiveRecord::Base
  include ActionView::Helpers::SanitizeHelper
  has_many :achievements, inverse_of: :custom_achievement_rule
  has_many :custom_achievement_receipts
  scope :enabled, -> { where(enabled: true) }

  before_validation :sanitize_text
  before_validation :record_enablement
  validates :title, presence: true, length: { maximum: 120 }
  validates :description, presence: true, length: { maximum: 1000 }
  validates :quote, length: { maximum: 240 }
  validates :category, inclusion: { in: Achievement::CATEGORIES.map(&:to_s) }
  validates :tier, inclusion: { in: Achievement::TIERS.map(&:to_s) }
  validates :points, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 10_000 }
  validates :target_count, numericality: { only_integer: true, greater_than_or_equal_to: 1,
    less_than_or_equal_to: PervokaAchievement::RuleCatalog::MAX_REPEATS }
  validates :event_name, inclusion: { in: PervokaAchievement::RuleCatalog::EVENTS.keys }
  validates :enabled, inclusion: { in: [true, false] }
  validate :valid_condition
  validate :immutable_active_definition
  validate :bounded_enabled_rules
  validate :bounded_total_rules, on: :create

  # This definition is identified by data, not a Ruby class name.
  def name
    "CustomRule:#{id}"
  end

  def parameter_name
    "custom_rule_#{id}"
  end

  def achievement_category
    category.to_sym
  end

  def achievement_tier
    tier.to_sym
  end

  def effective_points(_settings_cache = nil)
    points
  end

  def tags
    []
  end

  def icon_name
    'custom_rule'
  end

  def display_text(field)
    case field.to_sym
    when :title then PervokaAchievement::DisplayText.plain(title)
    when :description then PervokaAchievement::DisplayText.plain(description)
    when :quote then PervokaAchievement::DisplayText.plain(quote)
    end
  end

  def expression
    PervokaAchievement::RuleExpression.new(event_name, condition_json)
  end

  def condition
    expression.tree
  rescue PervokaAchievement::RuleExpression::Invalid
    { 'always' => true } if new_record? && condition_json.blank?
  end

  def previously_enabled?
    first_enabled_at.present?
  end

  private

  def bounded_total_rules
    errors.add(:base, :invalid) if self.class.count >= 500
  end

  def sanitize_text
    %i[title description quote].each do |field|
      next unless new_record? || will_save_change_to_attribute?(field)

      self[field] = strip_tags(self[field].to_s).strip
    end
  end

  def record_enablement
    return unless enabled? && (new_record? || will_save_change_to_enabled?)

    self.enabled_at = Time.current
    self.first_enabled_at ||= enabled_at
  end

  def valid_condition
    # A damaged persisted rule already fails closed in the worker. Permit
    # disabling it without rewriting its sealed condition, never enabling it.
    return if persisted? && enabled_in_database && !enabled? &&
              !will_save_change_to_condition_json? && !will_save_change_to_event_name? &&
              !will_save_change_to_target_count?
    expression
  rescue PervokaAchievement::RuleExpression::Invalid
    errors.add(:condition_json, :invalid)
  end

  def immutable_active_definition
    return unless persisted? && first_enabled_at_in_database.present?
    return unless will_save_change_to_event_name? || will_save_change_to_condition_json? || will_save_change_to_target_count?

    errors.add(:condition_json, :invalid)
  end

  def bounded_enabled_rules
    return unless enabled? && (new_record? || will_save_change_to_enabled? || will_save_change_to_event_name?)
    return if self.class.enabled.where(event_name: event_name).where.not(id: id).count <
              PervokaAchievement::RuleCatalog::MAX_ACTIVE_PER_EVENT

    errors.add(:enabled, I18n.t(:text_custom_rule_limit_reached, limit: PervokaAchievement::RuleCatalog::MAX_ACTIVE_PER_EVENT))
  end
end
