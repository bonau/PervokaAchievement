module PervokaAchievement
  # Only code-defined event handlers can run. The payload contains facts
  # captured at commit time rather than mutable records or private text.
  class DomainEventJob < ActiveJob::Base
    queue_as :default

    def perform(event_name, facts)
      return unless event_name == 'journal.created'

      actor = User.find_by(id: facts.fetch('actor_id'))
      return unless actor

      # Do not send duplicate mail/toasts if this event is retried or two
      # comments from the same user are processed concurrently.
      actor.with_lock do
        FirstCommentAchievement.check_comment(actor, notes_present: facts.fetch('notes_present'))
        DetailedReporterAchievement.check_comment(
          actor, notes_present: facts.fetch('notes_present'), notes_length: facts.fetch('notes_length')
        )
      end
    end
  end
end
