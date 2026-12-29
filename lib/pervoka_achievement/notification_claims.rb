require 'securerandom'

module PervokaAchievement
  # Both the layout fallback and foreground delivery use the same database
  # lease. No process-local queue and no marking delivered on GET/claim.
  module NotificationClaims
    BATCH_SIZE = 3
    LEASE = 30.seconds
    TOKEN = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

    def self.claim(user, now: Time.current)
      empty = { token: nil, notifications: [] }
      return empty unless user&.logged?

      scope = Achievement.where(user_id: user.id, notified_at: nil)
      eligible = scope.where('notification_claimed_at IS NULL OR notification_claimed_at <= ?', now - LEASE)
      ids = eligible.order(:id).limit(BATCH_SIZE).pluck(:id)
      return empty if ids.empty?

      # A conditional UPDATE arbitrates races across processes, tabs, and
      # page-load fallback. Do not rely on a stale SELECT to mark ownership.
      token = SecureRandom.uuid
      Achievement.transaction(requires_new: true) do
        count = eligible.where(id: ids).update_all(notification_claim_token: token, notification_claimed_at: now)
        next empty if count.zero?

        records = scope.where(notification_claim_token: token).includes(:custom_achievement_rule).order(:id)
        notifications = records.map do |award|
          { id: award.id, message: I18n.t(:'achievement.unlocked', title: Achievement.text_for(award, :title)) }
        end
        { token: token, notifications: notifications }
      end
    end

    # A stale lease cannot acknowledge a replacement token. Each successful
    # client acknowledgment atomically marks only its current user's claims.
    # Retry with the same token is harmless.
    def self.acknowledge(user, token, now: Time.current)
      return 0 unless user&.logged? && token.is_a?(String) && TOKEN.match?(token)

      Achievement.where(user_id: user.id, notified_at: nil, notification_claim_token: token)
                 .update_all(notified_at: now, notification_claimed_at: nil, notification_claim_token: nil)
    end
  end
end
