class FirstCommentAchievement < Achievement
  def self.category
    :social
  end

  def self.points
    10
  end

  def self.tags
    [:milestone, :teamwork]
  end

  def self.check_conditions_for(journal)
    user = journal.user
    return unless user.is_a?(User)

    check_comment(user, notes_present: journal.notes.present?)
  end

  def self.check_comment(user, notes_present:)
    check_conditions_for_actor(user) { notes_present }
  end
end
