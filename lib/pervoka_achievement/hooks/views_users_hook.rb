module PervokaAchievement
  module Hooks
    class ViewsUsersHook < Redmine::Hook::ViewListener
      render_on :view_account_left_bottom, partial: 'hooks/user_achievements'

      def view_layouts_base_html_head(context = {})
        stylesheet_link_tag('main', plugin: 'pervoka_achievement')
      end

      def view_layouts_base_body_bottom(context = {})
        return '' unless User.current.logged? && User.current.allowed_to?(:view_achievements, nil, global: true)

        return '' unless context[:controller]

        # Initial HTML remains a fallback if the foreground request is
        # unavailable. It claims a lease, but does not mark delivery.
        batch = begin
          PervokaAchievement::NotificationClaims.claim(User.current)
        rescue StandardError => error
          Rails.logger.error("PervokaAchievement notification claim failed (#{error.class})")
          { token: nil, notifications: [] }
        end

        context[:controller].send(:render_to_string, {
          partial: 'hooks/achievement_toast',
          locals: { batch: batch, notification_user_id: User.current.id }
        })
      end
    end
  end
end
