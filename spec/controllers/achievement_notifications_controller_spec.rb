require_relative '../spec_helper'

RSpec.describe AchievementNotificationsController, type: :controller do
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
    ours = FirstLoveAchievement.create!(user: user)
    theirs = FirstLoveAchievement.create!(user: other)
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
    award = FirstLoveAchievement.create!(user: user)
    post :claim, params: { expected_user_id: other.id }
    expect(response).to have_http_status(:forbidden)
    expect(award.reload.notification_claim_token).to be_nil
  end

  it 'cannot acknowledge a different user claim even with the same token' do
    award = FirstLoveAchievement.create!(user: other)
    claim = PervokaAchievement::NotificationClaims.claim(other)
    expect(claim[:notifications].map { |item| item[:id] }).to include(award.id)
    post :acknowledge, params: { expected_user_id: user.id, token: claim[:token] }
    expect(response).to have_http_status(:no_content)
    expect(award.reload.notified_at).to be_nil
  end

  it 'checks the permission for every claim and acknowledgement' do
    award = FirstLoveAchievement.create!(user: user)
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
    award = FirstLoveAchievement.create!(user: user)
    post :claim, params: { expected_user_id: user.id }
    # Redmine catches the invalid authenticity token and renders 422.
    expect(response).to have_http_status(422)
    expect(award.reload.notification_claim_token).to be_nil
  ensure
    described_class.allow_forgery_protection = previous
  end

  it 'rejects explicit Redmine API requests even with a valid API key' do
    previous = Setting.rest_api_enabled
    Setting.rest_api_enabled = '1'
    token = Token.create!(user: user, action: 'api')
    award = FirstLoveAchievement.create!(user: user)
    post :claim, params: { expected_user_id: user.id, key: token.value }, format: :json
    expect(response).to have_http_status(:unauthorized)
    expect(award.reload.notification_claim_token).to be_nil
  ensure
    token&.destroy
    Setting.rest_api_enabled = previous
  end

  it 'has no anonymous claim access' do
    request.session.delete(:user_id)
    User.current = User.anonymous
    post :claim, params: { expected_user_id: user.id }
    expect(response.status).to be_in([302, 401, 403])
    expect(response.body).not_to include('notifications')
  end
end
