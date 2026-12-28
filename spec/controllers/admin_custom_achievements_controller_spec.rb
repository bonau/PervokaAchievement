require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe AdminCustomAchievementsController, type: :controller do
  fixtures :users
  let(:admin) { User.find(1) }
  let(:member) { User.find(2) }
  let(:attributes) { { title: 'Custom test', description: 'Award text', event_name: 'issue.created',
    condition_json: '{"always":true}', target_count: '2', enabled: '1', points: '30' } }

  before do
    request.session[:user_id] = admin.id
    User.current = admin
  end
  after { User.current = nil }

  it 'creates and reopens a valid rule with only allowed fields' do
    post :create, params: { custom_achievement_rule: attributes.merge(id: 999_999) }
    rule = CustomAchievementRule.find_by!(title: 'Custom test')
    expect(response).to redirect_to(edit_admin_custom_achievement_path(rule))
    expect(rule.id).not_to eq(999_999)
    get :edit, params: { id: rule.id }
    expect(response).to have_http_status(:success)
    expect(assigns(:rule).condition).to eq('always' => true)
  end

  it 'rejects invalid conditions and disallows changing the rule after it is enabled' do
    post :create, params: { custom_achievement_rule: attributes.merge(condition_json: '{"any":[]}') }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(CustomAchievementRule.count).to eq(0)
    rule = CustomAchievementRule.create!(attributes)
    patch :update, params: { id: rule.id, custom_achievement_rule: { target_count: '1' } }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(rule.reload.target_count).to eq(2)
  end

  it 'denies ordinary users on both read and write routes' do
    request.session[:user_id] = member.id
    User.current = member
    get :index
    expect(response).to have_http_status(:forbidden)
    expect { post :create, params: { custom_achievement_rule: attributes } }.not_to change(CustomAchievementRule, :count)
    expect(response).to have_http_status(:forbidden)
  end

  it 'retains explicit browser forgery protection' do
    previous = described_class.allow_forgery_protection
    described_class.allow_forgery_protection = true
    expect { post :create, params: { custom_achievement_rule: attributes } }.not_to change(CustomAchievementRule, :count)
    expect(response).to have_http_status(:unprocessable_entity)
  ensure
    described_class.allow_forgery_protection = previous
  end
end
