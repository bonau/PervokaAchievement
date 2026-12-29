require 'securerandom'

# Records that an observation has already occurred, even when its retained
# history disqualifies it as a first. Never represents deleted historical data.
class FirstAchievementOccurrence < ActiveRecord::Base
  def self.observe(user_id, event_kind)
    # A savepoint keeps this ancillary operation atomic with event capture.
    transaction(requires_new: true) do
      key = { user_id: user_id, event_kind: event_kind }
      next false if where(key).exists?
      eligible = yield
      # Use ordinary INSERT on every adapter (including adapters without
      # insert_all conflict skipping). The unique index arbitrates races.
      create!(key.merge(token: SecureRandom.uuid))
      eligible
    end
  rescue ActiveRecord::RecordNotUnique
    # Handle the conflict only after the savepoint has rolled back, so the
    # source transaction is not left in an aborted state on PostgreSQL.
    false
  rescue StandardError => error
    # A failed observation is unknown, not a proven non-first event. The
    # typed rule interpreter rejects nil even under NOT or OR. Other facts
    # and events should still be captured when the source transaction survives.
    Rails.logger.error("PervokaAchievement first observation failed (#{error.class})")
    nil
  end
end
