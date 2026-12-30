# First-event snapshots are read-only in the source transaction. The worker
# claims the observation under the existing actor row lock, after commit.
class FirstAchievementOccurrence < ActiveRecord::Base
  # This read can fail independently (for example while the schema migrates).
  # Non-first must be known, not inferred from an unavailable history.
  def self.candidate
    transaction(requires_new: true) { yield }
  rescue *PervokaAchievement::TransientErrors::CLASSES
    # InnoDB may already have rolled back the entire source transaction.
    # Never return a success/unknown result for an aborted transaction.
    raise
  rescue StandardError => error
    Rails.logger.error("PervokaAchievement first candidate failed (#{error.class})")
    nil
  end

  # Called after the actor's row has been locked by the worker. A schema-4
  # marker has neither new field and is authoritative (already observed).
  def self.resolve(user_id, event_kind, event_id, occurred_at, eligible)
    return nil unless eligible == true || eligible == false

    row = find_by(user_id: user_id, event_kind: event_kind)
    if row.nil?
      create!(user_id: user_id, event_kind: event_kind, token: event_id,
              claimed_event_id: eligible ? event_id : nil,
              earliest_nonfirst_at: eligible ? nil : occurred_at)
      return eligible
    end

    return false if row.claimed_event_id.nil? && row.earliest_nonfirst_at.nil?
    return row.claimed_event_id == event_id if row.claimed_event_id

    if eligible
      return false unless occurred_at < row.earliest_nonfirst_at

      row.update!(claimed_event_id: event_id)
      true
    else
      row.update!(earliest_nonfirst_at: occurred_at) if occurred_at < row.earliest_nonfirst_at
      false
    end
  end
end
