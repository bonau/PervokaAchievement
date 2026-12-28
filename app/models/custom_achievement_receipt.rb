class CustomAchievementReceipt < ActiveRecord::Base
  belongs_to :custom_achievement_rule
  belongs_to :user
  validates :event_id, presence: true, length: { is: 36 }

  Progress = Struct.new(:current_count, :target_count) do
    def percentage
      [(current_count.to_f / target_count * 100).floor, 100].min
    end
  end

  def self.progresses_for(user, definitions)
    counts = where(user_id: user.id).group(:custom_achievement_rule_id).count
    definitions.each_with_object({}) do |definition, result|
      next unless definition.is_a?(CustomAchievementRule) && definition.target_count > 1

      result[definition.name] = Progress.new(counts.fetch(definition.id, 0), definition.target_count)
    end
  end
end
