class CreateFirstAchievementOccurrences < ActiveRecord::Migration[6.1]
  def change
    create_table :first_achievement_occurrences do |t|
      t.integer :user_id, null: false
      t.string :event_kind, limit: 32, null: false
      t.string :token, limit: 36, null: false
    end
    add_index :first_achievement_occurrences, [:user_id, :event_kind], unique: true,
              name: 'idx_first_achievement_occurrence'
  end
end
