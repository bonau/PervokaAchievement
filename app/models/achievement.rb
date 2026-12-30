class Achievement < ActiveRecord::Base
  CATEGORIES = [:issue, :project, :wiki, :social, :general].freeze
  TAGS = [:milestone, :exploratory, :fun, :skill, :teamwork].freeze
  TIERS = [:bronze, :silver, :gold].freeze

  belongs_to :user
  belongs_to :custom_achievement_rule, optional: true
  after_create_commit :publish_committed_award
  validate :known_type_on_create, on: :create
  validates :user, presence: true

  class << self
    attr_accessor :registered_achievements
  end

  self.registered_achievements = []

  # Only classes registered by trusted plugin code are valid STI identities.
  # Unknown historical types remain readable without loading a constant from a
  # persisted string. Metadata that no longer exists is explicitly unknown.
  ArchivedDefinition = Struct.new(:name) do
    def category; :general; end
    def tier; :unknown; end
    def tags; []; end
    def target_count; nil; end
    def icon_name; 'custom_rule'; end
    def parameter_name; name.underscore; end
    def effective_points(settings_cache = nil)
      setting = settings_cache ? settings_cache[name] : AchievementSetting.find_by(achievement_type: name)
      setting&.custom_points
    end
    def locale_prefix(field = nil)
      'achievement.archived' + (field ? ".#{field}" : '')
    end
  end

  def self.registered_class_for(type_name)
    return Achievement if type_name == Achievement.sti_name
    # Built-in identities are an immutable code-owned manifest; resolving a
    # name from this manifest also works before development-mode eager loading.
    if (seed = PervokaAchievement::BuiltinRules.for_type(type_name))
      return seed.legacy_type.constantize
    end
    registered_achievements.reverse_each.find { |klass| klass.name.present? && klass.sti_name == type_name }
  end

  # What currently owns a stored type: a registered class first, otherwise an
  # active plugin definition. nil means that nothing may issue it any more.
  # registered_class_for keeps returning only classes, as STI requires.
  def self.issuer_for(type_name)
    registered_class_for(type_name) || PervokaAchievement::PluginDefinitions.active_for_type(type_name)
  end

  def self.find_sti_class(type_name)
    klass = Achievement.registered_class_for(type_name)
    return klass if klass && (klass == self || klass < self)
    return self if self == Achievement && klass.nil?

    raise ActiveRecord::SubclassNotFound, 'Unregistered achievement type'
  end
  private_class_method :find_sti_class

  def known_type_on_create
    errors.add(:type, :invalid) if self[:type].present? && !Achievement.issuer_for(self[:type])
  end
  private :known_type_on_create

  def self.with_actor_lock(user)
    return unless user&.persisted?
    User.transaction do
      next unless User.lock.find_by(id: user.id)
      yield
    end
  end

  def self.known_score(records, settings_cache = nil)
    records.sum { |record| record.definition.effective_points(settings_cache) || 0 }
  end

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
    return custom_achievement_rule if custom_achievement_rule
    return self.class unless instance_of?(Achievement) && self[:type].present?

    PervokaAchievement::PluginDefinitions.active_for_type(self[:type]) || ArchivedDefinition.new(self[:type])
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
    custom = PervokaAchievement::DisplayText.plain(custom) if custom.present?
    if definition.is_a?(ArchivedDefinition)
      return custom.presence || I18n.t(definition.locale_prefix(field), type: definition.name,
        default: field.to_sym == :title ? definition.name : '')
    end
    custom.presence || I18n.t(definition.locale_prefix(field))
  end

  # Stable identity for subscribers, independent of Ruby classes.
  def achievement_key
    definition.respond_to?(:key) ? definition.key : definition.name
  end

  def publish_committed_award
    deliver_mail
    fire_unlocked_event
  end

  def deliver_mail
    Mailer.achievement_unlocked(user, id).deliver_later
  rescue StandardError => error
    Rails.logger.error("PervokaAchievement award notification enqueue failed (#{error.class})")
  end

  def fire_unlocked_event
    payload = { user: user, achievement: self, achievement_class: self.class }
    payload[:achievement_key] = achievement_key
    payload[:achievement_definition] = definition unless definition.is_a?(Class)
    PervokaAchievement::Api.fire_event(:achievement_unlocked, payload)
  rescue StandardError => error
    Rails.logger.error("PervokaAchievement committed award event failed (#{error.class})")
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
    Achievement.with_actor_lock(user) do
      next unless AchievementSetting.enabled?(self)
      next if user.achievements.where(type: sti_name).lock.exists?

      progress = AchievementProgress.where(user_id: user.id, achievement_type: name).lock.first ||
        AchievementProgress.new(user: user, achievement_type: name)
      progress.current_count = (progress.current_count || 0) + increment
      progress.save!
      user.award(self) if progress.complete?
    end
  end

  def self.inherited(base)
    super
    Achievement.registered_achievements << base
  end
end
