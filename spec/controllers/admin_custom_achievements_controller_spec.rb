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

  it 'keeps historical encoded text when the decoded custom-rule form is submitted unchanged' do
    rule = CustomAchievementRule.create!(attributes)
    rule.update_columns(title: 'Use &lt;code&gt;', description: 'R&amp;D', quote: 'a &lt; b')
    original = rule.reload.attributes.slice('title', 'description', 'quote', 'updated_at')
    patch :update, params: { id: rule.id, custom_achievement_rule: {
      title: 'Use <code>', description: 'R&D', quote: 'a < b'
    } }
    expect(response).to redirect_to(edit_admin_custom_achievement_path(rule))
    expect(rule.reload.attributes.slice(*original.keys)).to eq(original)

    patch :update, params: { id: rule.id, custom_achievement_rule: {
      title: 'Use <code>', description: 'Changed <b>text</b>', quote: 'a < b', points: '31'
    } }
    expect(rule.reload.title).to eq('Use &lt;code&gt;')
    expect(rule.description).to eq('Changed text')
    expect(rule.quote).to eq('a &lt; b')
    expect(rule.points).to eq(31)
  end

  it 'warns the administrator about pre-existing excess enabled rules' do
    stub_const('PervokaAchievement::RuleCatalog::MAX_ACTIVE_PER_EVENT', 1)
    CustomAchievementRule.create!(attributes)
    excess = CustomAchievementRule.create!(attributes.merge(enabled: false))
    excess.update_columns(enabled: true)
    get :index
    expect(assigns(:over_limit_events)).to eq('issue.created' => 2)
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
