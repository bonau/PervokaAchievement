module PervokaAchievement
  # Only catalog-defined events and closed rule expressions can run. The payload contains facts
  # captured at commit time rather than mutable records or private text.
  class DomainEventJob < ActiveJob::Base
    queue_as :default
    # Event facts belong in the queue only, never in the application log.
    self.log_arguments = false
    retry_on(*TransientErrors::CLASSES, wait: 5.seconds, attempts: 5)

    def perform(event_name, facts)
      # A damaged packet must not select a user: a query also accepts an array.
      return unless facts.is_a?(Hash) && facts['actor_id'].is_a?(Integer)

      core = RuleCatalog::EVENTS.key?(event_name)
      # A plugin event is validated again here: the queue is another process,
      # possibly another version, and its definition may no longer exist.
      return reject_plugin_event(event_name) unless core || PluginEvents.valid_packet?(event_name, facts)

      # Serialize awards for the same actor, including re-deliveries.
      # Redmine's User#lock! locks the account, not the database row.
      PluginDefinitions.with_binding_snapshot do
        User.transaction do
          actor = User.lock.find_by(id: facts.fetch('actor_id'))
          next unless actor

          core ? RuleEngine.evaluate(event_name, actor, facts) : PluginEvents.evaluate(event_name, actor, facts)
        end
      end
    end

    private

    def reject_plugin_event(event_name)
      reason = PluginDefinitions.event(event_name) ? 'invalid_schema' : 'unknown_event'
      PluginEvents.report('event_failed', event_name, reason)
    end
  end
end
