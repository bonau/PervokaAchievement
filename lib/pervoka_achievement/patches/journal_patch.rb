module PervokaAchievement
  module Patches
    module JournalPatch
      extend ActiveSupport::Concern

      prepended do
        after_create_commit :publish_achievement_event
      end

      # Compatibility for callers using the old synchronous hook explicitly.
      def check_achievement
        FirstCommentAchievement.check_conditions_for(self)
        DetailedReporterAchievement.check_conditions_for(self)
      end

      private

      def publish_achievement_event
        DomainEvents.journal_created(self)
      end
    end
  end
end
