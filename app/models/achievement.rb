class Achievement < ActiveRecord::Base
  CATEGORIES = [:issue, :project, :wiki, :social, :general].freeze
  TAGS = [:milestone, :exploratory, :fun, :skill, :teamwork].freeze
  TIERS = [:bronze, :silver, :gold].freeze

  # `type` is the stable identity of an award, not the name of a Ruby class.
  self.inheritance_column = nil

  belongs_to :user
  belongs_to :custom_achievement_rule, optional: true
  after_create_commit :publish_committed_award
  # Checked on creation and whenever the identity changes. Odd historical rows
  # stay readable and can still be marked as notified.
  validate :one_known_identity, if: :identity_changed?
  validates :user, presence: true

  # A type that nothing defines any more. Metadata that no longer exists is
  # explicitly unknown and scores nothing, except for a point override.
  # Awards without any identity (before v1.2) keep the tier and points that the
  # former base class gave them.
  ArchivedDefinition = Struct.new(:name, :tier, :points) do
    def category; :general; end
    def tags; []; end
    def target_count; nil; end
    def icon_name; 'custom_rule'; end
    def parameter_name; name.underscore; end
    def effective_points(settings_cache = nil)
      setting = settings_cache ? settings_cache[name] : AchievementSetting.for_type(name)
      setting&.custom_points || points
    end
    def locale_prefix(field = nil)
      'achievement.archived' + (field ? ".#{field}" : '')
    end
  end
  UNTYPED = ArchivedDefinition.new('Achievement', :bronze, 10).freeze

  class << self
    # The definition that may currently issue a type. nil: nothing may.
    # Exact comparison, whatever the collation of the database.
    def definition_for_type(type)
      PervokaAchievement::BuiltinRules.for_type(type) || PervokaAchievement::PluginDefinitions.active_for_type(type)
    end

    # Everything that code defines, in the order of pages and REST.
    def available_definitions
      PervokaAchievement::BuiltinRules.definitions + PervokaAchievement::PluginDefinitions.active
    end

    # Whether the user has an award that `definition` reads as this type. MySQL
    # ignores letter case in a query, and a row with a custom rule is an award
    # of that rule whatever its type.
    def awarded?(user_id, type)
      where(user_id: user_id, type: type, custom_achievement_rule_id: nil).pluck(:type).include?(type)
    end

    # Stored types that nothing defines, with their number of awards, by name.
    # The key nil stands for awards without any identity.
    def undefined_types
      column = "#{quoted_table_name}.#{connection.quote_column_name('type')}"
      # Types that differ only in letter case are different types.
      column = "BINARY #{column}" if connection.adapter_name.match?(/mysql|trilogy/i)
      rows = left_joins(:custom_achievement_rule).where(custom_achievement_rules: { id: nil })
      counts = rows.group(Arel.sql(column)).pluck(Arel.sql(column), Arel.sql('COUNT(*)'))
      result = Hash.new(0)
      counts.each do |type, count|
        type = type&.dup&.force_encoding(Encoding::UTF_8).presence
        result[type] += count unless type && definition_for_type(type)
      end
      result.sort_by { |type, _count| type.to_s }.to_h
    end

    def known_score(records, settings_cache = nil)
      records.sum { |record| record.definition.effective_points(settings_cache) || 0 }
    end

    # User ID => [known score, number of awards]. Reads columns instead of
    # building a record for each award, and looks up each identity only once.
    def totals_for(user_ids, settings_cache)
      rows = where(user_id: user_ids).pluck(:user_id, :type, :custom_achievement_rule_id)
      rules = CustomAchievementRule.where(id: rows.map(&:last).compact.uniq).index_by(&:id)
      points = Hash.new do |known, (type, rule_id)|
        definition = rules[rule_id] || definition_without_rule(type)
        known[[type, rule_id]] = definition.effective_points(settings_cache) || 0
      end
      rows.each_with_object({}) do |(user_id, type, rule_id), totals|
        total = (totals[user_id] ||= [0, 0])
        total[0] += points[[type, rule_id]]
        total[1] += 1
      end
    end

    def definition_without_rule(type)
      return UNTYPED if type.blank?

      definition_for_type(type) || ArchivedDefinition.new(type, :unknown)
    end

    def tiers
      TIERS
    end

    def all_tags
      TAGS
    end

    def categories
      CATEGORIES
    end

    def definition_for(value)
      value.is_a?(Achievement) ? value.definition : value
    end

    def category_for(value)
      definition_for(value).category.to_sym
    end

    def text_for(value, field, settings_cache = nil)
      definition = definition_for(value)
      return definition.display_text(field) if definition.is_a?(CustomAchievementRule)

      setting = settings_cache ? settings_cache[definition.name] : AchievementSetting.for_type(definition.name)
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

    # Fails when the subclass is loaded, which in production is at startup.
    def inherited(_subclass)
      PervokaAchievement::LegacyInterface.removed!('subclasses of Achievement')
    end
  end

  # A custom award refers to its rule by foreign key, every other award to its
  # definition by type.
  def definition
    custom_achievement_rule || Achievement.definition_without_rule(type)
  end

  # Stable identity for subscribers, independent of Ruby classes.
  def achievement_key
    definition.respond_to?(:key) ? definition.key : definition.name
  end

  def publish_committed_award
    PervokaAchievement::CommittedAward.new(self).committed!
  end

  def deliver_mail
    Mailer.achievement_unlocked(user, id).deliver_later
  rescue StandardError => error
    Rails.logger.error("PervokaAchievement award notification enqueue failed (#{error.class})")
  end

  def fire_unlocked_event
    PervokaAchievement::Api.fire_event(:achievement_unlocked, {
      user: user, achievement: self, achievement_key: achievement_key, achievement_definition: definition
    })
  rescue StandardError => error
    Rails.logger.error("PervokaAchievement committed award event failed (#{error.class})")
  end

  private

  def identity_changed?
    new_record? || will_save_change_to_type? || will_save_change_to_custom_achievement_rule_id?
  end

  def one_known_identity
    if custom_achievement_rule_id || custom_achievement_rule
      errors.add(:type, :invalid) unless type.nil?
      errors.add(:custom_achievement_rule, :invalid) unless custom_achievement_rule
    elsif type.blank? || !Achievement.definition_for_type(type)
      errors.add(:type, :invalid)
    end
  end
end
