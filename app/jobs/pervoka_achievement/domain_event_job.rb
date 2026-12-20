module PervokaAchievement
  # Only code-defined event handlers can run. The payload contains facts
  # captured at commit time rather than mutable records or private text.
  class DomainEventJob < ActiveJob::Base
    queue_as :default

    def perform(event_name, facts)
      return unless event_name == 'journal.created'

      # Serialize awards for the same actor, including re-deliveries.
      # Redmine's User#lock! locks the account, not the database row.
      User.transaction do
        actor = User.lock.find_by(id: facts.fetch('actor_id'))
        next unless actor

        FirstCommentAchievement.check_comment(actor, notes_present: facts.fetch('notes_present'))
        DetailedReporterAchievement.check_comment(
          actor, notes_present: facts.fetch('notes_present'), notes_length: facts.fetch('notes_length')
        )
      end
    end
  end
end
