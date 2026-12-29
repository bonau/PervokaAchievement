class AddNotificationClaimToAchievements < ActiveRecord::Migration[6.1]
  def change
    add_column :achievements, :notification_claim_token, :string, limit: 36
    add_column :achievements, :notification_claimed_at, :datetime
    add_index :achievements, [:user_id, :notified_at, :notification_claimed_at, :id],
      name: 'idx_achievement_notification_pending'
    add_index :achievements, [:user_id, :notification_claim_token],
      name: 'idx_achievement_notification_claim'
  end
end
