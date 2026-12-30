module PervokaAchievement
  module Patches
    module TimeEntryPatch
      extend ActiveSupport::Concern

      prepended do
        after_create :publish_time_entry_achievement_event
      end

      private

      def publish_time_entry_achievement_event
        DomainEvents.time_entry_created(self)
      end
    end
  end
end
