module PervokaAchievement
  module Patches
    module IssuePatch
      extend ActiveSupport::Concern

      prepended do
        after_save :capture_achievement_event
      end

      private

      def capture_achievement_event
        DomainEvents.issue_saved(self)
      end
    end
  end
end
