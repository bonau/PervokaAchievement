require 'time'

module PervokaAchievement
  module RuleEngine
    UUID = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i

    # Actor is locked by DomainEventJob. Every rule gets its own savepoint:
    # receipt and award are atomic; one failing rule cannot abort others.
    def self.evaluate(event, actor, facts)
      return unless actor.active? && actor.logged?
      return unless facts['schema_version'] == RuleCatalog::SCHEMA_VERSION
      return unless facts['event_id'].is_a?(String) && UUID.match?(facts['event_id'])
      return unless facts['occurred_at'].is_a?(String) && facts['occurred_at'].bytesize <= 40
      occurred_at = Time.iso8601(facts['occurred_at'])
      ids = CustomAchievementRule.enabled.where(event_name: event).order(:id)
                                 .limit(RuleCatalog::MAX_ACTIVE_PER_EVENT + 1).pluck(:id)
      if ids.size > RuleCatalog::MAX_ACTIVE_PER_EVENT
        Rails.logger.error('PervokaAchievement active rule limit exceeded')
        return
      end

      ids.each { |id| evaluate_one(id, event, actor, facts, occurred_at) }
    rescue ArgumentError, TypeError
      # Invalid packet data is not a match.
      nil
    end

    def self.evaluate_one(id, event, actor, facts, occurred_at)
      CustomAchievementRule.transaction(requires_new: true) do
        rule = CustomAchievementRule.lock.find_by(id: id)
        next unless rule&.enabled? && rule.event_name == event && rule.enabled_at && occurred_at >= rule.enabled_at
        next if Achievement.exists?(user_id: actor.id, custom_achievement_rule_id: rule.id)
        next unless rule.expression.matches?(facts)

        if rule.target_count > 1
          receipts = CustomAchievementReceipt.where(custom_achievement_rule_id: rule.id, user_id: actor.id)
          next if receipts.exists?(event_id: facts['event_id'])

          count = receipts.count
          if count < rule.target_count
            receipts.create!(event_id: facts['event_id'])
            count += 1
          end
          next if count < rule.target_count
        end
        Achievement.create!(user: actor, custom_achievement_rule: rule)
      end
    rescue StandardError => error
      Rails.logger.error("PervokaAchievement custom rule #{id} failed (#{error.class})")
    end
    private_class_method :evaluate_one
  end
end
