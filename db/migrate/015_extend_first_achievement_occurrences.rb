class ExtendFirstAchievementOccurrences < ActiveRecord::Migration[6.1]
  def change
    # Both new fields NULL means an observation recorded by 1.x up to schema 4.
    # It is permanently non-first, even if the original source has been deleted.
    add_column :first_achievement_occurrences, :claimed_event_id, :string, limit: 36
    add_column :first_achievement_occurrences, :earliest_nonfirst_at, :datetime, precision: 6
  end
end
