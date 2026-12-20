module PervokaAchievement
  module DomainEvents
    def self.journal_created(journal)
      DomainEventJob.perform_later('journal.created', {
        'actor_id' => journal.user_id,
        'subject_id' => journal.id,
        'occurred_at' => journal.created_on.iso8601,
        'notes_present' => journal.notes.present?,
        'notes_length' => journal.notes.to_s.length
      })
    rescue StandardError => error
      # The comment has already committed; never surface a queue outage as
      # a failed comment save. Do not log the comment or exception payload.
      Rails.logger.error("PervokaAchievement journal.created enqueue failed (journal=#{journal.id}, #{error.class})")
    end
  end
end
