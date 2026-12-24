module PervokaAchievement
  module Patches
    module WikiContentPatch
      extend ActiveSupport::Concern

      prepended do
        after_save_commit :publish_wiki_achievement_event
      end

      # Keep the legacy synchronous entry point for external callers.
      def check_achievement
        WikiEditorAchievement.check_conditions_for(self)
      end

      private

      def publish_wiki_achievement_event
        DomainEvents.wiki_updated(self)
      end
    end
  end
end
