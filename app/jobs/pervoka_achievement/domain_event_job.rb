module PervokaAchievement
  # Only catalog-defined events and closed rule expressions can run. The payload contains facts
  # captured at commit time rather than mutable records or private text.
  class DomainEventJob < ActiveJob::Base
    queue_as :default
    retry_on ActiveRecord::Deadlocked, ActiveRecord::LockWaitTimeout, wait: 5.seconds, attempts: 5

    def perform(event_name, facts)
      return unless RuleCatalog::EVENTS.key?(event_name) && facts.is_a?(Hash) && facts['actor_id']

      # Serialize awards for the same actor, including re-deliveries.
      # Redmine's User#lock! locks the account, not the database row.
      User.transaction do
        actor = User.lock.find_by(id: facts.fetch('actor_id'))
        next unless actor

        RuleEngine.evaluate(event_name, actor, facts)
      end
    end
  end
end
