module PervokaAchievement
  module Patches
    module MemberPatch
      extend ActiveSupport::Concern

      prepended do
        after_create :capture_achievement_event
      end

      private

      def capture_achievement_event
        DomainEvents.member_created(self)
      end
    end
  end
end
