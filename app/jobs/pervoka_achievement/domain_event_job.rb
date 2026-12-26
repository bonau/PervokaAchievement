module PervokaAchievement
  # Only code-defined event handlers can run. The payload contains facts
  # captured at commit time rather than mutable records or private text.
  class DomainEventJob < ActiveJob::Base
    queue_as :default

    def perform(event_name, facts)
      return unless %w[journal.created attachment.saved time_entry.created wiki.updated].include?(event_name)

      # Serialize awards for the same actor, including re-deliveries.
      # Redmine's User#lock! locks the account, not the database row.
      User.transaction do
        actor = User.lock.find_by(id: facts.fetch('actor_id'))
        next unless actor

        case event_name
        when 'journal.created'
          FirstCommentAchievement.check_comment(actor, notes_present: facts.fetch('notes_present'))
          DetailedReporterAchievement.check_comment(
            actor, notes_present: facts.fetch('notes_present'), notes_length: facts.fetch('notes_length')
          )
        when 'attachment.saved'
          AttachAPictureAchievement.check_attachment(actor, eligible: facts.fetch('image_in_project'))
          PaperworkAchievement.check_attachment(actor, eligible: facts.fetch('paperwork_eligible'))
        when 'time_entry.created'
          TimeTrackerAchievement.check_actor(actor)
        when 'wiki.updated'
          WikiEditorAchievement.check_actor(actor)
        end
      end
    end
  end
end
