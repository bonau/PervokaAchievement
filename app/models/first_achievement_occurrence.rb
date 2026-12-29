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
      token = SecureRandom.uuid
      # All supported adapters implement conflict skipping for insert_all.
      # The unique key is the arbiter; a locking read sees the winner even
      # under MySQL's repeatable-read snapshots. No award or user lock here.
      insert_all([key.merge(token: token)])
      eligible && where(key).lock.first.token == token
    end
  end
end
