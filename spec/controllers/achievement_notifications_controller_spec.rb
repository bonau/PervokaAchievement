require_relative '../spec_helper'

RSpec.describe AchievementNotificationsController, type: :controller do
  include ActiveSupport::Testing::TimeHelpers

  fixtures :users, :projects, :roles, :members, :member_roles, :enabled_modules

  let(:user) { User.find(2) }
  let(:other) { User.find(1) }
  before do
    Role.where.not(builtin: Role::BUILTIN_ANONYMOUS).each { |role| role.add_permission!(:view_achievements) }
    request.session[:user_id] = user.id
    request.session[:tk] = user.generate_session_token
    request.headers['Accept'] = 'application/json'
    User.current = user
  end
  after { User.current = nil }

  it 'claims only the signed-in permitted user and returns no-store localized text' do
    ours = Achievement.create!(type: 'FirstLoveAchievement', user: user)
    theirs = Achievement.create!(type: 'FirstLoveAchievement', user: other)
    post :claim, params: { expected_user_id: user.id, user_id: other.id }
    expect(response).to have_http_status(:ok)
    expect(response.headers['Cache-Control']).to include('no-store')
    body = JSON.parse(response.body)
    expect(body.fetch('notifications').map { |entry| entry.fetch('id') }).to eq([ours.id])
    expect(body.fetch('notifications').first.fetch('message')).to include(Achievement.text_for(ours, :title))
    expect(ours.reload.notified_at).to be_nil
    expect(theirs.reload.notification_claim_token).to be_nil
    token = body.fetch('token')
    post :acknowledge, params: { expected_user_id: user.id, token: token, user_id: other.id }
    expect(response).to have_http_status(:no_content)
    expect(ours.reload.notified_at).to be_present
    expect(theirs.reload.notified_at).to be_nil
    post :claim, params: { expected_user_id: user.id }
    expect(JSON.parse(response.body).fetch('notifications')).to be_empty
  end

  it 'does not allow an older tab or a forged expected recipient to claim' do
    award = Achievement.create!(type: 'FirstLoveAchievement', user: user)
    post :claim, params: { expected_user_id: other.id }
    expect(response).to have_http_status(:forbidden)
    expect(award.reload.notification_claim_token).to be_nil
  end

  it 'cannot acknowledge a different user claim even with the same token' do
    award = Achievement.create!(type: 'FirstLoveAchievement', user: other)
    claim = PervokaAchievement::NotificationClaims.claim(other)
    expect(claim[:notifications].map { |item| item[:id] }).to include(award.id)
    post :acknowledge, params: { expected_user_id: user.id, token: claim[:token] }
    expect(response).to have_http_status(:no_content)
    expect(award.reload.notified_at).to be_nil
  end

  it 'checks the permission for every claim and acknowledgement' do
    award = Achievement.create!(type: 'FirstLoveAchievement', user: user)
    claim = PervokaAchievement::NotificationClaims.claim(user)
    Role.all.each { |role| role.remove_permission!(:view_achievements) }
    post :claim, params: { expected_user_id: user.id }
    expect(response).to have_http_status(:forbidden)
    post :acknowledge, params: { expected_user_id: user.id, token: claim[:token] }
    expect(response).to have_http_status(:forbidden)
    expect(award.reload.notified_at).to be_nil
  end

  it 'rejects malformed tokens without acknowledging a record' do
    post :acknowledge, params: { expected_user_id: user.id, token: { bogus: 'value' } }
    expect(response).to have_http_status(:bad_request)
  end

  it 'keeps CSRF verification enabled for both actions' do
    expect(described_class._process_action_callbacks.map(&:filter)).to include(:verify_authenticity_token)
  end

  it 'rejects an actual session POST without a CSRF token when protection is enabled' do
    previous = described_class.allow_forgery_protection
    described_class.allow_forgery_protection = true
    award = Achievement.create!(type: 'FirstLoveAchievement', user: user)
    post :claim, params: { expected_user_id: user.id }
    # A rejected background POST renders 422 without changing the session.
    expect(response).to have_http_status(422)
    expect(award.reload.notification_claim_token).to be_nil
  ensure
    described_class.allow_forgery_protection = previous
  end

  describe 'rejected browser authenticity tokens' do
    around do |example|
      previous = described_class.allow_forgery_protection
      described_class.allow_forgery_protection = true
      example.run
    ensure
      described_class.allow_forgery_protection = previous
    end

    let(:autologin_name) { controller.send(:autologin_cookie_name) }
    let(:autologin_value) { user.generate_autologin_token }

    before do
      cookies[autologin_name] = autologin_value
      # A well-formed masked token from an unrelated (old) CSRF secret.
      request.headers['X-CSRF-Token'] = Base64.urlsafe_encode64(SecureRandom.random_bytes(64), padding: false)
    end

    def expect_session_unchanged
      user_id, session_token = [request.session[:user_id], request.session[:tk]]
      yield
      expect(response).to have_http_status(422)
      expect(response.headers['Cache-Control']).to include('no-store')
      expect([request.session[:user_id], request.session[:tk]]).to eq([user_id, session_token])
      expect(cookies[autologin_name]).to eq(autologin_value)
      expect(response.cookies.key?(autologin_name)).to eq(false)
    end

    it 'rejects a stale claim without mutating session, cookies or awards' do
      award = Achievement.create!(type: 'FirstLoveAchievement', user: user)
      expect_session_unchanged do
        post :claim, params: { expected_user_id: user.id }
      end
      expect(award.reload.notification_claim_token).to be_nil
      expect(award.notified_at).to be_nil
    end

    it 'rejects a stale acknowledgement without mutating session, cookies or the lease' do
      award = Achievement.create!(type: 'FirstLoveAchievement', user: user)
      claim = PervokaAchievement::NotificationClaims.claim(user)
      claimed_at = award.reload.notification_claimed_at
      expect_session_unchanged do
        post :acknowledge, params: { expected_user_id: user.id, token: claim[:token] }
      end
      expect(award.reload.notification_claim_token).to eq(claim[:token])
      expect(award.notification_claimed_at).to eq(claimed_at)
      expect(award.notified_at).to be_nil
    end

    it 'preserves the anonymous session used by an open login form' do
      request.session.delete(:user_id)
      request.session.delete(:tk)
      form_secret = Base64.urlsafe_encode64(SecureRandom.random_bytes(32), padding: false)
      request.session[:_csrf_token] = form_secret
      post :claim, params: { expected_user_id: user.id }
      expect(response).to have_http_status(422)
      expect(request.session[:_csrf_token]).to eq(form_secret)
      expect(request.session[:user_id]).to be_nil
      expect(cookies[autologin_name]).to eq(autologin_value)
      expect(response.cookies.key?(autologin_name)).to eq(false)
    end
  end

  it 'rejects explicit Redmine API requests even with a valid API key' do
    previous = Setting.rest_api_enabled
    Setting.rest_api_enabled = '1'
    token = Token.create!(user: user, action: 'api')
    award = Achievement.create!(type: 'FirstLoveAchievement', user: user)
    post :claim, params: { expected_user_id: user.id, key: token.value }, format: :json
    expect(response).to have_http_status(:unauthorized)
    expect(award.reload.notification_claim_token).to be_nil
  ensure
    token&.destroy
    Setting.rest_api_enabled = previous
  end


  describe 'existing browser session' do
    around do |example|
      lifetime, timeout = Setting.session_lifetime, Setting.session_timeout
      Setting.session_lifetime = '0'
      Setting.session_timeout = '30'
      example.run
    ensure
      Setting.session_lifetime = lifetime
      Setting.session_timeout = timeout
    end

    let(:session_token) { Token.find_by!(action: 'session', user_id: user.id, value: request.session[:tk]) }

    it 'keeps both token timestamps unchanged across successive claims and acknowledgements' do
      token = session_token
      baseline = 3.minutes.ago.change(usec: 0)
      token.update_columns(created_on: baseline, updated_on: baseline)
      award = Achievement.create!(type: 'FirstLoveAchievement', user: user)

      [0, 4, 12, 25].each do |minutes|
        travel_to(baseline + minutes.minutes + 2.minutes) do
          post :claim, params: { expected_user_id: user.id }
          expect(response).to have_http_status(:ok)
          packet = JSON.parse(response.body)
          if packet['token']
            post :acknowledge, params: { expected_user_id: user.id, token: packet['token'] }
            expect(response).to have_http_status(:no_content)
          end
          expect(token.reload.updated_on.to_i).to eq(baseline.to_i)
          expect(token.created_on.to_i).to eq(baseline.to_i)
        end
      end
      expect(award.reload.notified_at).to be_present
    end

    it 'returns unauthorized at the idle deadline for claim and acknowledgement without renewing or auto-signing in' do
      token = session_token
      baseline = 30.minutes.ago.change(usec: 0)
      token.update_columns(created_on: baseline, updated_on: baseline)
      award = Achievement.create!(type: 'FirstLoveAchievement', user: user)
      claim = PervokaAchievement::NotificationClaims.claim(user)
      expect(controller).not_to receive(:try_to_autologin)
      travel_to(baseline + 30.minutes) do
        post :claim, params: { expected_user_id: user.id }
        expect(response).to have_http_status(:unauthorized)
        expect(response.headers['Cache-Control']).to include('no-store')
        post :acknowledge, params: { expected_user_id: user.id, token: claim[:token] }
        expect(response).to have_http_status(:unauthorized)
      end
      expect(award.reload.notified_at).to be_nil
      expect(token.reload.updated_on.to_i).to eq(baseline.to_i)
    end

    it 'rejects a lifetime-expired token even if activity was recent' do
      Setting.session_lifetime = '60'
      token = session_token
      token.update_columns(created_on: 61.minutes.ago, updated_on: 1.minute.ago)
      post :claim, params: { expected_user_id: user.id }
      expect(response).to have_http_status(:unauthorized)
    end

    it 'accepts unexpired tokens when both time limits are disabled but still rejects revoked tokens' do
      Setting.session_timeout = '0'
      token = session_token
      token.update_columns(created_on: 7.days.ago, updated_on: 7.days.ago)
      post :claim, params: { expected_user_id: user.id }
      expect(response).to have_http_status(:ok)
      token.destroy!
      post :claim, params: { expected_user_id: user.id }
      expect(response).to have_http_status(:unauthorized)
    end

    it 'never uses a persistent autologin cookie to start a background session' do
      request.session.delete(:user_id)
      request.session.delete(:tk)
      cookies[controller.send(:autologin_cookie_name)] = user.generate_autologin_token
      expect(controller).not_to receive(:try_to_autologin)
      post :claim, params: { expected_user_id: user.id }
      expect(response).to have_http_status(:unauthorized)
      expect(request.session[:user_id]).to be_nil
    end

    it 'cannot use another user session token' do
      request.session[:tk] = other.generate_session_token
      post :claim, params: { expected_user_id: user.id }
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'administrator polling policy' do
    it 'provides the current interval to existing pages' do
      allow(Setting).to receive(:plugin_pervoka_achievement).and_return('notification_poll_interval' => '15')
      post :claim, params: { expected_user_id: user.id }
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body).fetch('poll_interval')).to eq(15)
    end

    it 'stops claims when polling is disabled without blocking acknowledgements of page-load notifications' do
      allow(Setting).to receive(:plugin_pervoka_achievement).and_return('notification_poll_interval' => '0')
      award = Achievement.create!(type: 'FirstLoveAchievement', user: user)
      post :claim, params: { expected_user_id: user.id }
      expect(response).to have_http_status(:forbidden)
      expect(award.reload.notification_claim_token).to be_nil
      batch = PervokaAchievement::NotificationClaims.claim(user)
      post :acknowledge, params: { expected_user_id: user.id, token: batch[:token] }
      expect(response).to have_http_status(:no_content)
      expect(award.reload.notified_at).to be_present
    end
  end

  it 'has no anonymous claim access' do
    request.session.delete(:user_id)
    User.current = User.anonymous
    post :claim, params: { expected_user_id: user.id }
    expect(response).to have_http_status(:unauthorized)
    expect(response.body).not_to include('notifications')
  end
end
