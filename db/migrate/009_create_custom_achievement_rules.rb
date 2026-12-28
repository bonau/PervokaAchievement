class CreateCustomAchievementRules < ActiveRecord::Migration[6.1]
  def change
    create_table :custom_achievement_rules do |t|
      t.string :title, limit: 120, null: false
      t.text :description, null: false
      t.string :quote, limit: 240, null: false, default: ''
      t.string :category, null: false, default: 'general'
      t.string :tier, null: false, default: 'bronze'
      t.integer :points, null: false, default: 10
      t.string :event_name, null: false
      t.text :condition_json, null: false
      t.integer :target_count, null: false, default: 1
      t.boolean :enabled, null: false, default: false
      t.datetime :first_enabled_at, precision: 6
      t.datetime :enabled_at, precision: 6
      t.timestamps
    end
    add_index :custom_achievement_rules, [:event_name, :enabled], name: 'idx_custom_rules_event_enabled'
    add_reference :achievements, :custom_achievement_rule, foreign_key: true,
                  index: { name: 'idx_achievements_custom_rule' }
    add_index :achievements, [:user_id, :custom_achievement_rule_id], unique: true,
              name: 'idx_unique_custom_award'
    create_table :custom_achievement_receipts do |t|
      t.references :custom_achievement_rule, null: false, foreign_key: true,
                   index: { name: 'idx_custom_receipts_rule' }
      t.integer :user_id, null: false
      t.string :event_id, limit: 36, null: false
    end
    add_index :custom_achievement_receipts, [:custom_achievement_rule_id, :user_id, :event_id],
              unique: true, name: 'idx_unique_custom_rule_receipt'
    add_index :custom_achievement_receipts, [:user_id, :custom_achievement_rule_id],
              name: 'idx_custom_receipts_user'
  end
end
