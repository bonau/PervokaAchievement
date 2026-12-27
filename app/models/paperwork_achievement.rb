class PaperworkAchievement < Achievement
  def self.category
    :general
  end

  def self.points
    10
  end

  def self.tags
    [:exploratory]
  end

  def self.check_conditions_for(attachment)
    user = attachment.author
    return unless user.is_a?(User)
    return unless eligible_container?(attachment.container)

    super(user, attachment) do |_u, a|
      !a.image?
    end
  end

  def self.eligible_container?(container)
    container.is_a?(Project) || container.is_a?(Issue) || container.is_a?(WikiPage)
  end

  def self.check_attachment(actor, eligible:)
    check_conditions_for_actor(actor) { eligible }
  end
end
