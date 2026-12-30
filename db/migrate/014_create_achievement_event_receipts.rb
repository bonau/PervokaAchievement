class CreateAchievementEventReceipts < ActiveRecord::Migration[6.1]
  def change
    create_table :achievement_event_receipts do |t|
      t.string :achievement_type, limit: 100, null: false
      t.integer :user_id, null: false
      t.string :event_id, limit: 36, null: false
    end
    add_index :achievement_event_receipts, [:user_id, :achievement_type, :event_id], unique: true,
              name: 'idx_unique_achievement_event_receipt'
  end
end
