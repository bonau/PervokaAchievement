module PervokaAchievement
  module Patches
    module MailerPatch
      extend ActiveSupport::Concern

      def achievement_unlocked(user, achievement)
        # New queue entries store only an ID, not the legacy STI class GlobalID.
        # Keep the old object argument usable for queued 1.x deliveries.
        achievement = Achievement.find_by(id: achievement, user_id: user.id) if achievement.is_a?(Integer)
        return unless achievement && achievement.user_id == user.id

        set_language_if_valid user.language
        @achievement = [:title, :description, :quote].each_with_object({}) do |field, texts|
          texts[field] = Achievement.text_for(achievement, field)
        end
        mail :to => user.mail,
          :subject => l(:"achievement.unlocked", :title => @achievement[:title])
      end
    end
  end
end
