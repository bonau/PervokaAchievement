module PervokaAchievement
  # The mail and the achievement_unlocked event of one stored award.
  class CommittedAward < TransactionParticipant
    def initialize(award)
      super()
      @award = award
    end

    private

    # Neither step raises.
    def run
      @award.deliver_mail
      @award.fire_unlocked_event
    end
  end
end
