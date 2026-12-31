class AchievementProgress < ActiveRecord::Base
  belongs_to :user

  validates :achievement_type, presence: true
  validates :user_id, uniqueness: { scope: :achievement_type }

  def self.for(user, definition)
    identity = { user_id: user.id, achievement_type: definition.name }
    # Exact also on MySQL, where a query ignores letter case.
    where(identity).find { |progress| progress.achievement_type == definition.name } || new(identity)
  end

  def target_count
    definition&.target_count
  end

  def percentage
    return 0 unless target_count&.positive?
    [(current_count.to_f / target_count * 100).floor, 100].min
  end

  def complete?
    return false unless target_count
    current_count >= target_count
  end

  private

  def definition
    Achievement.definition_for_type(achievement_type)
  end
end
