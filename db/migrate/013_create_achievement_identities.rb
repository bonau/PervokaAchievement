class CreateAchievementIdentities < ActiveRecord::Migration[6.1]
  def change
    create_table :achievement_identities do |t|
      t.string :definition_key, limit: 100, null: false
      t.string :stored_type, limit: 100, null: false
      # Lowercase copy: the same collision rule on every database collation.
      t.string :stored_type_key, limit: 100, null: false
      t.datetime :created_at, null: false
    end
    add_index :achievement_identities, :definition_key, unique: true, name: 'idx_achievement_identity_key'
    add_index :achievement_identities, :stored_type_key, unique: true, name: 'idx_achievement_identity_type'
  end
end
