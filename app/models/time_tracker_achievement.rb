class TimeTrackerAchievement < Achievement
  def self.category
    :issue
  end

  def self.points
    10
  end

  def self.tags
    [:milestone]
  end

  def self.check_conditions_for(time_entry)
    user = time_entry.user
    return unless user.is_a?(User)

    check_actor(user)
  end

  def self.check_actor(user)
    check_conditions_for_actor(user) { true }
  end
end
