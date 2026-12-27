class WikiEditorAchievement < Achievement
  def self.category
    :wiki
  end

  def self.points
    10
  end

  def self.tags
    [:milestone, :exploratory]
  end

  def self.check_conditions_for(wiki_content)
    user = wiki_content.author
    return unless user.is_a?(User)

    check_actor(user)
  end

  def self.check_actor(user)
    check_conditions_for_actor(user) { true }
  end
end
