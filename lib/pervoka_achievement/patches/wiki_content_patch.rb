module PervokaAchievement
  module Patches
    module WikiContentPatch
      extend ActiveSupport::Concern

      prepended do
        after_save :publish_wiki_achievement_event
      end

      private

      def publish_wiki_achievement_event
        DomainEvents.wiki_updated(self)
      end
    end
  end
end
