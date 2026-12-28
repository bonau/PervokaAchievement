require 'securerandom'

module PervokaAchievement
  module DomainEvents
    # Called within the Redmine save/transition transaction. Only immutable
    # scalar facts are retained. Publish after the outermost actual commit.
    def self.capture(record, name, actor_id, facts = {}, occurred_at: Time.current)
      return unless actor_id

      payload = {
        'actor_id' => actor_id, 'subject_id' => record.id,
        'occurred_at' => occurred_at.iso8601(6),
        'schema_version' => RuleCatalog::SCHEMA_VERSION, 'event_id' => SecureRandom.uuid
      }.merge(facts)
      record.class.connection.add_transaction_record(CommittedEvent.new(name, payload))
    end

    def self.journal_created(journal)
      capture(journal, 'journal.created', journal.user_id, {
        'notes_present' => journal.notes.present?,
        'notes_length' => journal.notes.to_s.length
      })
    rescue StandardError => error
      log_capture_failure('journal.created', error)
    end

    def self.attachment_saved(attachment)
      image = attachment.image?
      image_in_project = image && attachment.project.is_a?(Project)
      paperwork = !image && paperwork_container?(attachment.container)
      return unless image_in_project || paperwork

      capture(attachment, 'attachment.saved', attachment.author_id, {
        'image_in_project' => image_in_project, 'paperwork_eligible' => paperwork
      })
    rescue StandardError => error
      log_capture_failure('attachment.saved', error)
    end

    def self.paperwork_container?(container)
      container.is_a?(Project) || container.is_a?(Issue) || container.is_a?(WikiPage)
    end

    def self.time_entry_created(entry)
      capture(entry, 'time_entry.created', entry.user_id, {
        'hours' => entry.hours.to_f, 'project_id' => entry.project_id
      })
    rescue StandardError => error
      log_capture_failure('time_entry.created', error)
    end

    def self.wiki_updated(content)
      capture(content, 'wiki.updated', content.author_id)
    rescue StandardError => error
      log_capture_failure('wiki.updated', error)
    end

    def self.issue_saved(issue)
      now = Time.current
      actor = User.current
      actor_id = actor.id if actor.is_a?(User)
      common = {
        'tracker_id' => issue.tracker_id, 'tracker_name' => issue.tracker&.name,
        'tracker_name_normalized' => issue.tracker&.name&.downcase,
        'project_id' => issue.project_id, 'author_id' => issue.author_id,
        'priority_position' => issue.priority&.position
      }
      if issue.saved_change_to_assigned_to_id?
        assignee = issue.assigned_to
        if assignee.is_a?(User)
          capture(issue, 'issue.assigned', assignee.id, common.merge(
            'first_love' => Issue.where(assigned_to_id: [assignee.id] + assignee.group_ids).exists?
          ), occurred_at: now)
        end
        if actor_id && issue.assigned_to_id == actor_id && issue.author_id == actor_id
          capture(issue, 'issue.self_assigned', actor_id, common, occurred_at: now)
        end
      end

      if issue.previously_new_record? && issue.author.is_a?(User)
        author_id = issue.author_id
        count = Issue.where(author_id: author_id).joins(:tracker).distinct.count('trackers.id')
        capture(issue, 'issue.created', author_id, common.merge(
          'first_issue' => Issue.where(author_id: author_id).exists?,
          'bug' => issue.tracker.present? && issue.tracker.name.casecmp('bug').zero?,
          'multi_tracker' => count >= 3, 'distinct_trackers_by_author' => count
        ), occurred_at: now)
      end

      if issue.saved_change_to_status_id? && issue.closed?
        capture(issue, 'issue.closed', actor_id, common.merge(
          'hours_since_created' => issue.created_on && (now - issue.created_on) / 3600.0,
          'days_until_due' => issue.due_date && (issue.due_date - now.to_date).to_i,
          'speed_runner' => issue.created_on.present? && (now - issue.created_on) < 24.hours,
          'early_bird' => issue.due_date.present? && now.to_date <= issue.due_date,
          'long_haul' => issue.created_on.present? && (now - issue.created_on) >= 30.days,
          'priority_expert' => issue.priority.present? && issue.priority.position <= 2
        ), occurred_at: now)
      end

      night = now.hour >= 22 || now.hour < 5
      weekend = now.saturday? || now.sunday?
      capture(issue, 'issue.saved', actor_id, common.merge(
        'night_owl' => night, 'weekend_warrior' => weekend,
        'local_hour' => now.hour, 'local_weekday' => now.wday
      ), occurred_at: now)
    rescue StandardError => error
      log_capture_failure('issue.saved', error)
    end

    def self.project_transition(project, event, expected_status)
      actor = User.current
      # Core Redmine uses update_all (no model callbacks).
      project.reload
      return unless project.status == expected_status && actor.is_a?(User)

      capture(project, event, actor.id)
    rescue StandardError => error
      log_capture_failure(event, error)
    end

    def self.member_created(member)
      principal = member.principal
      return unless principal.is_a?(User)

      count = principal.memberships.joins(:project).where(projects: { status: Project::STATUS_ACTIVE }).count
      capture(member, 'member.created', principal.id, { 'team_player' => count >= 3, 'active_memberships' => count })
    rescue StandardError => error
      log_capture_failure('member.created', error)
    end

    def self.log_capture_failure(name, error)
      Rails.logger.error("PervokaAchievement #{name} snapshot failed (#{error.class})")
    end
    private_class_method :log_capture_failure
  end
end
