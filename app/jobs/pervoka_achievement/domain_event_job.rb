module PervokaAchievement
  # Only code-defined event handlers can run. The payload contains facts
  # captured at commit time rather than mutable records or private text.
  class DomainEventJob < ActiveJob::Base
    queue_as :default

    def perform(event_name, facts)
      return unless %w[journal.created attachment.saved time_entry.created wiki.updated issue.assigned issue.self_assigned issue.created issue.closed issue.saved project.closed project.reopened member.created].include?(event_name)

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
        when 'issue.assigned'
          FirstLoveAchievement.check_conditions_for_actor(actor) { facts.fetch('first_love') }
        when 'issue.self_assigned'
          SelfAssignedAchievement.check_conditions_for_actor(actor) { true }
        when 'issue.created'
          CreateFirstIssueAchievement.check_conditions_for_actor(actor) { facts.fetch('first_issue') }
          BugHunterAchievement.check_conditions_for_actor(actor) { facts.fetch('bug') }
          MultiTrackerAchievement.check_conditions_for_actor(actor) { facts.fetch('multi_tracker') }
        when 'issue.closed'
          ResolveFirstIssueAchievement.check_conditions_for_actor(actor) { true }
          SpeedRunnerAchievement.check_conditions_for_actor(actor) { facts.fetch('speed_runner') }
          EarlyBirdAchievement.check_conditions_for_actor(actor) { facts.fetch('early_bird') }
          LongHaulAchievement.check_conditions_for_actor(actor) { facts.fetch('long_haul') }
          PriorityExpertAchievement.check_conditions_for_actor(actor) { facts.fetch('priority_expert') }
        when 'issue.saved'
          NightOwlAchievement.check_conditions_for_actor(actor) { facts.fetch('night_owl') }
          WeekendWarriorAchievement.check_conditions_for_actor(actor) { facts.fetch('weekend_warrior') }
        when 'project.closed'
          CloseProjectAchievement.check_conditions_for_actor(actor) { true }
        when 'project.reopened'
          ItMustBeKiddingAchievement.check_conditions_for_actor(actor) { true }
        when 'member.created'
          TeamPlayerAchievement.check_conditions_for_actor(actor) { facts.fetch('team_player') }
        end
      end
    end
  end
end
