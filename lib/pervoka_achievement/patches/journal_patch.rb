module PervokaAchievement
  module Patches
    module JournalPatch
      extend ActiveSupport::Concern

      prepended do
        after_create :publish_achievement_event
      end

      private

      def publish_achievement_event
        DomainEvents.journal_created(self)
      end
    end
  end
end
