module PervokaAchievement
  module Patches
    module MemberPatch
      extend ActiveSupport::Concern

      prepended do
        after_create :capture_achievement_event
      end

      def check_achievement
        TeamPlayerAchievement.check_conditions_for(self)
      end
      private

      def capture_achievement_event
        DomainEvents.member_created(self)
      end
    end
  end
end
