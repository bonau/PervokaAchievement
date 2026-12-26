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
    # Redmine can create an unattached upload first, then save again when it
    # assigns the container. Evaluate both committed creates and updates.
    def self.attachment_saved(attachment)
      return unless attachment.author_id

      image = attachment.image?
      image_in_project = image && attachment.project.is_a?(Project)
      paperwork_eligible = !image && PaperworkAchievement.eligible_container?(attachment.container)
      return unless image_in_project || paperwork_eligible

      DomainEventJob.perform_later('attachment.saved', {
        'actor_id' => attachment.author_id,
        'subject_id' => attachment.id,
        'occurred_at' => Time.current.iso8601,
        'image_in_project' => image_in_project,
        'paperwork_eligible' => paperwork_eligible
      })
    rescue StandardError => error
      Rails.logger.error("PervokaAchievement attachment.saved enqueue failed (attachment=#{attachment.id}, #{error.class})")
    end
    # TimeTracker historically awards the user whose time is logged, not
    # the author who entered it or the current request user.
    def self.time_entry_created(time_entry)
      return unless time_entry.user_id

      DomainEventJob.perform_later('time_entry.created', {
        'actor_id' => time_entry.user_id,
        'subject_id' => time_entry.id,
        'occurred_at' => time_entry.created_on.iso8601
      })
    rescue StandardError => error
      Rails.logger.error("PervokaAchievement time_entry.created enqueue failed (time_entry=#{time_entry.id}, #{error.class})")
    end

    # Preserve the legacy after_save behavior: the first save and subsequent
    # committed edits qualify. Do not serialize wiki text or edit comments.
    def self.wiki_updated(wiki_content)
      return unless wiki_content.author_id

      DomainEventJob.perform_later('wiki.updated', {
        'actor_id' => wiki_content.author_id,
        'subject_id' => wiki_content.id,
        'occurred_at' => wiki_content.updated_on.iso8601
      })
    rescue StandardError => error
      Rails.logger.error("PervokaAchievement wiki.updated enqueue failed (wiki_content=#{wiki_content.id}, #{error.class})")
    end
  end
end
