module PervokaAchievement
  module Patches
    module AttachmentPatch
      extend ActiveSupport::Concern

      prepended do
        after_save_commit :publish_attachment_achievement_event
      end

      # Preserve callers that explicitly request the legacy synchronous check.
      def check_achievement
        AttachAPictureAchievement.check_conditions_for(self)
        PaperworkAchievement.check_conditions_for(self)
      end

      private

      def publish_attachment_achievement_event
        DomainEvents.attachment_saved(self)
      end
    end
  end
end
