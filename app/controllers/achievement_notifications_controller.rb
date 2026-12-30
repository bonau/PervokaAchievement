class AchievementNotificationsController < ApplicationController
  around_action do |_controller, action|
    PervokaAchievement::PluginDefinitions.with_binding_snapshot { action.call }
  end

  protect_from_forgery with: :exception, prepend: true
  # Prepended after the line above, so it runs before the CSRF check. These
  # requests only read the session. A late answer must never put an older
  # session cookie over the one that another tab received when signing in.
  prepend_before_action :keep_session_cookie
  before_action :notification_access

  # These endpoints intentionally use the browser session and CSRF
  # protection; the existing REST authentication contract is not extended.
  def claim
    interval = PervokaAchievement::NotificationSettings.poll_interval
    return head :forbidden if interval.zero?

    render json: PervokaAchievement::NotificationClaims.claim(User.current).merge(poll_interval: interval)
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

  def keep_session_cookie
    request.session_options[:skip] = true
  end

  # A rejected background POST must not change the foreground browser's
  # authentication state. Keep the inherited authenticity-token verification,
  # but do not run the host's session-mutating failure handler here.
  def handle_unverified_request
    response.headers['Cache-Control'] = 'private, no-store'
    head :unprocessable_entity
  end

  # Replace only the inherited expiration callback for this controller.
  # Background delivery requires an existing browser session and must not
  # create/renew one. The normal Redmine user setup and other guards remain.
  def session_expiration
    response.headers['Cache-Control'] = 'private, no-store'
    Setting.check_cache
    if api_request? || session[:user_id].blank? || session[:tk].blank?
      return head :unauthorized
    end

    token = Token.where(user_id: session[:user_id], action: 'session', value: session[:tk].to_s)
    clock = Time.current
    columns = Token.arel_table
    token = token.where(columns[:updated_on].not_eq(nil))
    if Setting.session_lifetime?
      token = token.where(columns[:created_on].gt(clock - Setting.session_lifetime.to_i.minutes))
    end
    if Setting.session_timeout?
      token = token.where(columns[:updated_on].gt(clock - Setting.session_timeout.to_i.minutes))
    end
    head :unauthorized unless token.exists?
  end

  def notification_access
    if api_request? || !User.current.logged? || !User.current.active? ||
       User.current.id.to_s != session[:user_id].to_s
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
