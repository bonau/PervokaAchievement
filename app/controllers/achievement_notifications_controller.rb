class AchievementNotificationsController < ApplicationController
  protect_from_forgery with: :exception, prepend: true
  before_action :notification_access

  # These endpoints intentionally use the browser session and CSRF
  # protection; the existing REST authentication contract is not extended.
  def claim
    render json: PervokaAchievement::NotificationClaims.claim(User.current)
  end

  def acknowledge
    token = params[:token]
    unless token.is_a?(String) && PervokaAchievement::NotificationClaims::TOKEN.match?(token)
      return head :bad_request
    end

    PervokaAchievement::NotificationClaims.acknowledge(User.current, token)
    head :no_content
  end

  private

  def notification_access
    response.headers['Cache-Control'] = 'private, no-store'
    if api_request? || !User.current.logged?
      head :unauthorized
      return
    end

    # Reject old tabs after an account change. Never use the parameter as
    # the recipient; the authenticated User.current is the only authority.
    unless User.current.allowed_to?(:view_achievements, nil, global: true) &&
           params[:expected_user_id].to_s == User.current.id.to_s
      head :forbidden
    end
  end
end
