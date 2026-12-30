class CreateAchievementIdentities < ActiveRecord::Migration[6.1]
  # Another plugin's migration may already have created it: see ensure_table!.
  def up
    AchievementIdentity.ensure_table!
  end

  def down
    drop_table :achievement_identities, if_exists: true
    AchievementIdentity.reset_column_information
  end
end
