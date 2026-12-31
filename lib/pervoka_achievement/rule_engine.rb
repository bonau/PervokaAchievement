require 'time'

module PervokaAchievement
  module RuleEngine
    UUID = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i

    # Actor is locked by DomainEventJob. Every rule gets its own savepoint:
    # receipt and award are atomic; one failing rule cannot abort others.
    def self.evaluate(event, actor, facts)
      # v1.1 queued packets do not have a version or UUID. Their committed
      # snapshot still qualifies for builtin seeds, but never for custom rules.
      legacy_packet = !facts.key?('schema_version') && !facts.key?('event_id')
      occurred_at = current_packet_time(facts) unless legacy_packet
      return unless (legacy_packet || occurred_at) && actor.active? && actor.logged?

      # Corrected facts are not inferred from earlier snapshots. Preserve the
      # other legacy event contracts and all previously stored awards.
      corrected = [4, RuleCatalog::SCHEMA_VERSION].include?(facts['schema_version'])
      facts = resolve_first(event, actor, facts, occurred_at) if facts['schema_version'] == RuleCatalog::SCHEMA_VERSION
      facts = facts.except('priority_expert') unless corrected
      BuiltinRules.for_event(event).each { |seed| evaluate_seed(seed, actor, facts) }
      return if legacy_packet

      PluginEvents.evaluate(event, actor, facts)

      ids = CustomAchievementRule.enabled.where(event_name: event).order(:id)
                                 .limit(RuleCatalog::MAX_ACTIVE_PER_EVENT + 1).pluck(:id)
      if ids.size > RuleCatalog::MAX_ACTIVE_PER_EVENT
        Rails.logger.error('PervokaAchievement active rule limit exceeded')
        ids = ids.first(RuleCatalog::MAX_ACTIVE_PER_EVENT)
      end

      custom_facts = corrected ? facts : facts.except('first_issue', 'first_love')
      ids.each { |id| evaluate_one(id, event, actor, custom_facts, occurred_at) }
    rescue ArgumentError, TypeError
      # Invalid packet data is not a match.
      nil
    end

    # No schema <= 4 packet is reinterpreted. Its observation happened in
    # the source transaction, possibly before an upgrade.
    def self.resolve_first(event, actor, facts, occurred_at)
      field = { 'issue.created' => 'first_issue', 'issue.assigned' => 'first_love' }[event]
      return facts unless field && actor.active? && actor.logged?

      resolved = Achievement.transaction(requires_new: true) do
        FirstAchievementOccurrence.resolve(actor.id, event, facts.fetch('event_id'), occurred_at, facts[field])
      end
      facts.merge(field => resolved)
    rescue *TransientErrors::CLASSES
      raise
    rescue StandardError => error
      Rails.logger.error("PervokaAchievement first observation failed (#{error.class})")
      facts.merge(field => nil)
    end
    private_class_method :resolve_first

    def self.current_packet_time(facts)
      return unless RuleCatalog::SUPPORTED_SCHEMA_VERSIONS.include?(facts['schema_version'])
      # ASCII first: a pattern raises for an encoding that is not compatible.
      id, time = facts.values_at('event_id', 'occurred_at')
      return unless id.is_a?(String) && id.bytesize == 36 && id.ascii_only? && UUID.match?(id)
      return unless time.is_a?(String) && time.bytesize <= 40 && time.ascii_only?

      Time.iso8601(time)
    rescue ArgumentError, TypeError
      nil
    end

    def self.evaluate_seed(seed, actor, facts)
      Achievement.transaction(requires_new: true) do
        # Old v1.1/v1.2 snapshots lack some raw facts. Their compatibility
        # condition is another closed AST, not a secondary award path.
        legacy = ![3, 4, RuleCatalog::SCHEMA_VERSION].include?(facts['schema_version'])
        next unless seed.expression(legacy: legacy).matches?(facts)

        BuiltinRules.award(seed, actor)
      end
    rescue *TransientErrors::CLASSES
      raise
    rescue StandardError => error
      Rails.logger.error("PervokaAchievement builtin seed #{seed.rule_key} failed (#{error.class})")
    end
    private_class_method :evaluate_seed

    def self.evaluate_one(id, event, actor, facts, occurred_at)
      CustomAchievementRule.transaction(requires_new: true) do
        # Most rules do not match. Do not hold a cross-actor row lock while
        # rejecting them. The actor lock already serializes this user's receipts.
        rule = CustomAchievementRule.find_by(id: id)
        next unless eligible?(rule, event, occurred_at)
        next if Achievement.exists?(user_id: actor.id, custom_achievement_rule_id: rule.id)
        next unless rule.expression.matches?(facts)

        condition_json = rule.condition_json
        rule = CustomAchievementRule.lock.find_by(id: id)
        next unless eligible?(rule, event, occurred_at)
        # Enabled definitions are sealed, but recheck if out-of-band changes
        # altered the condition between the two reads.
        next if condition_json != rule.condition_json && !rule.expression.matches?(facts)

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
    rescue *TransientErrors::CLASSES
      raise
    rescue StandardError => error
      Rails.logger.error("PervokaAchievement custom rule #{id} failed (#{error.class})")
    end
    private_class_method :evaluate_one

    def self.eligible?(rule, event, occurred_at)
      rule&.enabled? && rule.event_name == event && rule.enabled_at && occurred_at >= rule.enabled_at
    end
    private_class_method :eligible?
  end
end
