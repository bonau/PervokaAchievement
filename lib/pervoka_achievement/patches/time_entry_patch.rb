module PervokaAchievement
  module Patches
    module TimeEntryPatch
      extend ActiveSupport::Concern

      prepended do
        after_create_commit :publish_time_entry_achievement_event
      end

      # Keep the legacy synchronous entry point for external callers.
      def check_achievement
        TimeTrackerAchievement.check_conditions_for(self)
      end

      private

      def publish_time_entry_achievement_event
        DomainEvents.time_entry_created(self)
      end
    end
  end
end
