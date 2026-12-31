module PervokaAchievement
  module Patches
    module AttachmentPatch
      extend ActiveSupport::Concern

      prepended do
        after_save :publish_attachment_achievement_event
      end

      private

      def publish_attachment_achievement_event
        DomainEvents.attachment_saved(self)
      end
    end
  end
end
