module PervokaAchievement
  # Only catalog-defined events and closed rule expressions can run. The payload contains facts
  # captured at commit time rather than mutable records or private text.
  class DomainEventJob < ActiveJob::Base
    queue_as :default
    # Event facts belong in the queue only, never in the application log.
    self.log_arguments = false
    retry_on(*TransientErrors::CLASSES, wait: 5.seconds, attempts: 5)

    def perform(event_name, facts)
      return unless facts.is_a?(Hash) && facts['actor_id']

      core = RuleCatalog::EVENTS.key?(event_name)
      # A plugin event is validated again here: the queue is another process,
      # possibly another version, and its definition may no longer exist.
      # A damaged core packet must not select a user either: a query also
      # accepts an array, and reads a string or a fraction as a number.
      valid = core ? facts['actor_id'].is_a?(Integer) : PluginEvents.valid_packet?(event_name, facts)
      return reject(event_name, known: core || PluginDefinitions.event(event_name)) unless valid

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

    def reject(event_name, known:)
      PluginEvents.report('event_failed', event_name, known ? 'invalid_schema' : 'unknown_event')
    end
  end
end
