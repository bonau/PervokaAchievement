require_relative '../spec_helper'

RSpec.describe 'Pages with plugin definitions' do
  shared_context 'with a sample plugin' do
    fixtures :users, :email_addresses, :projects, :roles, :members, :member_roles, :enabled_modules

    let(:api) { PervokaAchievement::Api }
    let(:user) { User.find(2) }
    let(:options) { { category: :social, tier: :gold, points: 30, tags: [:skill], target_count: 10 } }

    before do
      allow(Mailer).to receive(:achievement_unlocked).and_return(double(deliver_later: nil))
      allow(Redmine::Plugin).to receive(:installed?).and_call_original
      allow(Redmine::Plugin).to receive(:installed?).with('sample_plugin').and_return(true)
      Role.where.not(builtin: Role::BUILTIN_ANONYMOUS).each { |role| role.add_permission!(:view_achievements) }
    end

    after do
      User.current = nil
      api.reset!
    end

    def sign_in(account)
      request.session[:user_id] = account.id
      User.current = account
    end

    def migrate_to_definition
      api.define_achievement('sample_plugin:review', event: 'issue.closed', condition: { 'always' => true },
                                                     replaces: 'LegacyReviewAchievement', **options)
      api.adopt_type!('sample_plugin:review', 'LegacyReviewAchievement')
    end
  end

  describe AchievementsController, type: :controller do
    include_context 'with a sample plugin'
    render_views

    # JSON is an API request: the session alone is not accepted there.
    around do |example|
      previous = Setting.rest_api_enabled
      Setting.rest_api_enabled = '1'
      example.run
    ensure
      Setting.rest_api_enabled = previous
    end

    let(:api_key) { Token.create!(user: user, action: 'api').value }

    def snapshot(action)
      get action, params: { key: api_key }, format: :json
      expect(response).to have_http_status(:ok)
      JSON.parse(response.body)
    end

    it 'returns the profile and leaderboard JSON of the former class after the migration' do
      sign_in(user)
      AchievementProgress.create!(user: user, achievement_type: 'LegacyReviewAchievement', current_count: 4)
      migrate_to_definition
      migrated = snapshot(:index)
      entry = ->(body, group) { body.fetch(group).find { |item| item['type'] == 'LegacyReviewAchievement' } }
      expect(entry.call(migrated, 'locked')).to eq(
        'type' => 'LegacyReviewAchievement', 'name' => 'legacy_review_achievement', 'category' => 'social',
        'tier' => 'gold', 'points' => 30, 'tags' => ['skill'], 'target_count' => 10,
        'progress' => { 'current' => 4, 'target' => 10, 'percentage' => 40 }
      )
      Achievement.create!(user: user, type: 'LegacyReviewAchievement')
      expect(entry.call(snapshot(:index), 'unlocked')).to include('points' => 30, 'tags' => ['skill'], 'tier' => 'gold')
      expect(snapshot(:leaderboard).fetch('leaderboard').first).to include('score' => 30)
    end

    it 'returns points per achievement that add up to the total, also beside a setting in another letter case' do
      sign_in(user)
      AchievementSetting.create!(achievement_type: 'firstloveachievement', custom_points: 77)
      now = Time.current
      Achievement.insert_all!(%w[FirstLoveAchievement firstloveachievement].map do |type|
        { user_id: user.id, type: type, created_at: now, updated_at: now }
      end)
      body = snapshot(:index)
      expect(body.fetch('unlocked').to_h { |item| item.values_at('type', 'points') })
        .to eq('FirstLoveAchievement' => 10, 'firstloveachievement' => 77)
      expect(body.fetch('total_score')).to eq(87)
    end

    it 'renders locked, unlocked and disabled definitions' do
      sign_in(user)
      %w[locked unlocked disabled].each do |name|
        api.define_achievement("sample_plugin:#{name}", event: 'issue.closed', condition: { 'always' => true })
      end
      Achievement.create!(user: user, type: 'sample_plugin:unlocked')
      AchievementSetting.create!(achievement_type: 'sample_plugin:disabled', enabled: false)
      get :index
      expect(response).to have_http_status(:ok)
      expect(assigns(:unlockable_definitions).map(&:name)).to include('sample_plugin:locked')
      expect(assigns(:unlockable_definitions).map(&:name)).not_to include('sample_plugin:unlocked',
                                                                                 'sample_plugin:disabled')
    end
  end

  describe AdminAchievementsController, type: :controller do
    include_context 'with a sample plugin'
    render_views

    it 'edits active definitions and explains inactive ones' do
      sign_in(User.find(1))
      api.define_achievement('sample_plugin:ready', event: 'issue.closed', condition: { 'always' => true })
      api.define_achievement('sample_plugin:waiting', event: 'issue.closed', condition: { 'always' => true },
                                                      replaces: 'LegacyWaitingAchievement')
      get :index
      expect(response.body).to include('settings[sample_plugin:ready][custom_points]')
      expect(response.body).not_to include('settings[LegacyWaitingAchievement]')
      expect(response.body).to include('sample_plugin:waiting', 'inactive-achievement-definitions')
      patch :bulk_update, params: { settings: { 'sample_plugin:ready' => { enabled: '0', custom_points: '7' } } }
      definition = api.definition('sample_plugin:ready')
      expect(AchievementSetting.enabled?(definition)).to be(false)
      expect(definition.effective_points).to eq(7)
    end
  end
end
