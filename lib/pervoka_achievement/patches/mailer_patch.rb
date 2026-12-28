module PervokaAchievement
  module Patches
    module MailerPatch
      extend ActiveSupport::Concern

      def achievement_unlocked(user, achievement)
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
