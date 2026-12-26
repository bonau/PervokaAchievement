class DetailedReporterAchievement < Achievement
  def self.category
    :social
  end

  def self.points
    15
  end

  def self.tags
    [:skill, :exploratory]
  end

  def self.check_conditions_for(journal)
    user = journal.user
    return unless user.is_a?(User)

    check_comment(user, notes_present: journal.notes.present?, notes_length: journal.notes.to_s.length)
  end

  def self.check_comment(user, notes_present:, notes_length:)
    check_conditions_for_actor(user) { notes_present && notes_length >= 200 }
  end
end
