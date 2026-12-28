class Achievement < ActiveRecord::Base
  CATEGORIES = [:issue, :project, :wiki, :social, :general].freeze
  TAGS = [:milestone, :exploratory, :fun, :skill, :teamwork].freeze
  TIERS = [:bronze, :silver, :gold].freeze

  belongs_to :user
  belongs_to :custom_achievement_rule, optional: true
  after_create_commit :deliver_mail
  after_create :fire_unlocked_event, unless: :custom_achievement_rule_id?
  after_create_commit :fire_unlocked_event, if: :custom_achievement_rule_id?
  validates :user, presence: true

  class << self
    attr_accessor :registered_achievements
  end

  self.registered_achievements = []

  def self.category
    :general
  end

  def self.points
    10
  end

  def self.effective_points(settings_cache = nil)
    setting = if settings_cache
      settings_cache[name]
    else
      AchievementSetting.find_by(achievement_type: name)
    end
    setting&.custom_points || points
  end

  def self.tier
    :bronze
  end

  def self.tiers
    TIERS
  end

  def self.tags
    []
  end

  def self.all_tags
    TAGS
  end

  def self.categories
    CATEGORIES
  end

  # A custom award uses the base record with a stable foreign key, not a
  # dynamically generated STI subclass. Old classes remain usable in 1.x.
  def definition
    custom_achievement_rule || self.class
  end

  def self.definition_for(value)
    value.is_a?(Achievement) ? value.definition : value
  end

  def self.category_for(value)
    definition_for(value).category.to_sym
  end

  def self.text_for(value, field, settings_cache = nil)
    definition = definition_for(value)
    return definition.display_text(field) if definition.is_a?(CustomAchievementRule)

    setting = settings_cache ? settings_cache[definition.name] : AchievementSetting.find_by(achievement_type: definition.name)
    custom = case field.to_sym
             when :title then setting&.custom_title
             when :description then setting&.custom_description
             when :quote then setting&.custom_quote
             end
    custom.presence || I18n.t(definition.locale_prefix(field))
  end

  def deliver_mail
    Mailer.achievement_unlocked(user, self).deliver_later
  rescue StandardError => error
    Rails.logger.error("PervokaAchievement award notification enqueue failed (#{error.class})")
  end

  def fire_unlocked_event
    payload = { user: user, achievement: self, achievement_class: self.class }
    payload[:achievement_definition] = definition if custom_achievement_rule_id?
    PervokaAchievement::Api.fire_event(:achievement_unlocked, payload)
  end

  def self.icon_name
    parameter_name.chomp('_achievement')
  end

  def self.parameter_name
    self.name.underscore
  end

  def self.locale_prefix(name = nil)
    "achievement." + self.parameter_name + ( name ? "." + name.to_s : "" )
  end

  def locale_prefix(name = nil)
    self.class.locale_prefix(name)
  end

  # Override in subclasses to set a target count for progress-based achievements.
  # nil means single-stage (the default award-on-condition behavior).
  def self.target_count
    nil
  end

  def self.check_conditions_for(user, *args, &block)
    check_conditions_for_actor(user, *args, &block)
  end

  def self.check_conditions_for_actor(user, *args)
    return unless AchievementSetting.enabled?(self)
    if user and !user.awarded?(self) and yield(user, *args)
      user.award(self)
    end
  end

  # Increment progress toward a multi-stage achievement.
  # Awards automatically when target_count is reached.
  def self.increment_progress_for(user, increment: 1)
    return unless target_count
    return unless AchievementSetting.enabled?(self)
    return if user.awarded?(self)

    progress = AchievementProgress.for(user, self)
    progress.current_count = (progress.current_count || 0) + increment
    progress.save!
    user.award(self) if progress.complete?
  end

  def self.inherited(base)
    super
    Achievement.registered_achievements << base
  end
end
