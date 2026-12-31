require_relative '../spec_helper'

RSpec.describe 'Notification requests and the session cookie', type: :request do
  fixtures :users, :email_addresses, :projects, :roles, :members, :member_roles, :enabled_modules

  let(:user) { User.find(2) }
  let(:claim_path) { '/achievements/notifications/claim' }
  let(:acknowledge_path) { '/achievements/notifications/acknowledge' }

  before do
    Role.where.not(builtin: Role::BUILTIN_ANONYMOUS).each { |role| role.add_permission!(:view_achievements) }
    post '/login', params: { username: 'jsmith', password: 'jsmith' }
    expect(session[:user_id]).to eq(user.id)
  end

  def deliver(path, **params)
    post path, params: { expected_user_id: user.id }.merge(params), headers: { 'Accept' => 'application/json' }
    response.status
  end

  def session_cookie_written?
    Array(response.headers['Set-Cookie']).join("\n").include?('_redmine_session=')
  end

  it 'does not rewrite the cookie for successful, unauthorized and forbidden answers' do
    Achievement.create!(type: 'FirstLoveAchievement', user: user)
    expect([deliver(claim_path), session_cookie_written?]).to eq([200, false])
    token = JSON.parse(response.body).fetch('token')
    expect([deliver(acknowledge_path, token: token), session_cookie_written?]).to eq([204, false])
    expect([deliver(claim_path, expected_user_id: 1), session_cookie_written?]).to eq([403, false])
    Token.where(user_id: user.id, action: 'session').delete_all
    expect([deliver(claim_path), session_cookie_written?]).to eq([401, false])
  end

  it 'does not rewrite the cookie when the authenticity token is rejected' do
    # Set on the controller itself: other examples also give it a value of its own.
    previous = AchievementNotificationsController.allow_forgery_protection
    AchievementNotificationsController.allow_forgery_protection = true
    [claim_path, acknowledge_path].each do |path|
      expect([deliver(path), session_cookie_written?]).to eq([422, false])
    end
  ensure
    AchievementNotificationsController.allow_forgery_protection = previous
  end

  it 'leaves the session of normal pages working after background requests' do
    3.times { deliver(claim_path) }
    get '/achievements'
    expect(response).to have_http_status(:ok)
    expect(session[:user_id]).to eq(user.id)
    # Control: a normal page does write it, so the checks above are not empty.
    expect(session_cookie_written?).to be(true)
  end
end
