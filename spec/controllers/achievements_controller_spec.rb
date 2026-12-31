require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe AchievementsController, type: :controller do
  fixtures :users, :projects, :roles, :members, :member_roles, :enabled_modules

  let(:user) { User.find(2) }

  before do
    Role.where.not(builtin: Role::BUILTIN_ANONYMOUS).each { |role| role.add_permission!(:view_achievements) }
    request.session[:user_id] = user.id
    User.current = user
  end

  after { User.current = nil }

  describe 'GET #index' do
    it 'returns success' do
      get :index
      expect(response).to have_http_status(:success)
    end

    it 'assigns @all_definitions' do
      get :index
      expect(assigns(:all_definitions)).to be_a(Array)
      expect(assigns(:all_definitions)).to include(Achievement.definition_for_type('FirstLoveAchievement'))
    end

    it 'assigns @user_achievements' do
      get :index
      expect(assigns(:user_achievements)).not_to be_nil
    end

    it 'assigns @unlocked_definitions' do
      Achievement.create(type: 'FirstLoveAchievement', user: user)

      get :index
      expect(assigns(:unlocked_definitions)).to be_a(Array)
    end

    it 'assigns @unlockable_definitions' do
      get :index
      expect(assigns(:unlockable_definitions)).to be_a(Array)
    end

    it 'separates unlocked and unlockable as mutually exclusive' do
      Achievement.create(type: 'FirstLoveAchievement', user: user)

      get :index
      unlocked  = assigns(:unlocked_definitions)
      unlockable = assigns(:unlockable_definitions)

      expect(unlocked & unlockable).to be_empty
    end

    it 'covers all registered achievements between unlocked and unlockable' do
      get :index
      all        = assigns(:all_definitions)
      unlocked   = assigns(:unlocked_definitions)
      unlockable = assigns(:unlockable_definitions)

      expect((unlocked + unlockable).sort_by(&:name)).to eq all.sort_by(&:name)
    end

    it 'includes an awarded achievement in unlocked list' do
      Achievement.create(type: 'FirstLoveAchievement', user: user)

      get :index
      expect(assigns(:unlocked_definitions)).to include(Achievement.definition_for_type('FirstLoveAchievement'))
    end

    it 'assigns @achievements_by_category' do
      get :index
      by_cat = assigns(:achievements_by_category)
      expect(by_cat).to be_a(Hash)
      expect(by_cat.keys).to all(be_a(Symbol))
    end

    it 'groups achievements by their category' do
      get :index
      by_cat = assigns(:achievements_by_category)
      by_cat.each do |cat, achievements|
        achievements[:unlocked].each { |a| expect(a.class.category).to eq cat }
        achievements[:unlockable].each { |a| expect(a.category).to eq cat }
      end
    end

    it 'includes all registered achievements across categories' do
      get :index
      by_cat = assigns(:achievements_by_category)
      all_in_categories = by_cat.values.flat_map { |h| h[:unlocked].map(&:definition) + h[:unlockable] }.uniq
      expect(all_in_categories.sort_by(&:name)).to eq assigns(:all_definitions).sort_by(&:name)
    end

    context 'when an achievement is disabled' do
      before do
        AchievementSetting.create!(achievement_type: 'FirstLoveAchievement', enabled: false)
      end

      after { AchievementSetting.delete_all }

      it 'excludes disabled achievement from @all_definitions' do
        get :index
        expect(assigns(:all_definitions)).not_to include(Achievement.definition_for_type('FirstLoveAchievement'))
      end

      it 'excludes disabled achievement from @achievements_by_category' do
        get :index
        by_cat = assigns(:achievements_by_category)
        all_classes = by_cat.values.flat_map { |h| h[:unlocked].map(&:definition) + h[:unlockable] }
        expect(all_classes).not_to include(Achievement.definition_for_type('FirstLoveAchievement'))
      end
    end

    context 'when not logged in' do
      before do
        request.session[:user_id] = nil
        User.current = nil
      end

      it 'redirects to login' do
        get :index
        expect(response).to have_http_status(:redirect)
        expect(response.location).to include('/login')
      end
    end

    it 'assigns @user_setting' do
      get :index
      expect(assigns(:user_setting)).to be_a(AchievementUserSetting)
    end

    context 'permission check' do
      it 'enforces :view_achievements permission via before_action' do
        callbacks = described_class._process_action_callbacks
        filter_names = callbacks.select { |c| c.kind == :before }.map(&:filter)
        expect(filter_names).to include(:check_view_permission)
      end

      it 'denies access when the administrator revokes the permission' do
        Role.all.each { |role| role.remove_permission!(:view_achievements) }
        get :index
        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  describe 'GET #show' do
    let(:other_user) { User.find(3) }

    after { AchievementUserSetting.delete_all }

    context 'viewing own profile' do
      it 'returns success' do
        get :show, params: { id: user.id }
        expect(response).to have_http_status(:success)
      end

      it 'assigns @target_user' do
        get :show, params: { id: user.id }
        expect(assigns(:target_user)).to eq user
      end
    end

    context 'viewing another user with public profile' do
      before do
        AchievementUserSetting.create!(user: other_user, public_profile: true)
      end

      it 'returns success' do
        get :show, params: { id: other_user.id }
        expect(response).to have_http_status(:success)
      end

      it 'assigns @target_user to the other user' do
        get :show, params: { id: other_user.id }
        expect(assigns(:target_user)).to eq other_user
      end
    end

    context 'viewing another user without public profile' do
      it 'denies access' do
        get :show, params: { id: other_user.id }
        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'as admin viewing non-public profile' do
      let(:admin) { User.find(1) }

      before do
        request.session[:user_id] = admin.id
        User.current = admin
      end

      it 'returns success' do
        get :show, params: { id: other_user.id }
        expect(response).to have_http_status(:success)
      end
    end
  end

  describe 'GET #leaderboard' do
    before { Achievement.where(user_id: user.id).delete_all }

    it 'returns success' do
      get :leaderboard
      expect(response).to have_http_status(:success)
    end

    it 'assigns @leaderboard' do
      get :leaderboard
      expect(assigns(:leaderboard)).to be_a(Array)
    end

    it 'includes users with achievements sorted by score descending' do
      Achievement.create(type: 'FirstLoveAchievement', user: user)
      get :leaderboard
      leaderboard = assigns(:leaderboard)
      expect(leaderboard).not_to be_empty
      expect(leaderboard.first[:user]).to eq user
      expect(leaderboard.first[:score]).to eq Achievement.definition_for_type('FirstLoveAchievement').effective_points
      expect(leaderboard.first[:count]).to eq 1
    end

    it 'excludes users without any achievements' do
      get :leaderboard
      leaderboard = assigns(:leaderboard)
      user_ids = leaderboard.map { |e| e[:user].id }
      expect(user_ids).not_to include(user.id)
    end

    it 'lists visible award holders even when their detailed profiles are private' do
      other_user = User.find(3)
      Achievement.create!(type: 'FirstLoveAchievement', user: user)
      Achievement.create!(type: 'FirstLoveAchievement', user: other_user)
      get :leaderboard
      expect(assigns(:leaderboard).map { |entry| entry[:user] }).to include(user)
      expect(assigns(:leaderboard).map { |entry| entry[:user] }).to include(other_user)
    end

    it 'does not list an opted-in user outside visible projects' do
      Role.update_all(users_visibility: 'members_of_visible_projects')
      hidden = User.create!(login: 'synthetic-outside-project', firstname: 'Outside', lastname: 'Fixture',
        mail: 'outside-fixture@example.test', status: User::STATUS_ACTIVE)
      Achievement.create!(type: 'FirstLoveAchievement', user: hidden)
      AchievementUserSetting.create!(user: hidden, public_profile: true)
      get :leaderboard
      expect(assigns(:leaderboard).map { |entry| entry[:user] }).not_to include(hidden)
    end

    context 'with rendered pages' do
      render_views

      # Rows and achievements may not add queries.
      def queries(action, **params)
        count = 0
        counter = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
          count += 1 if payload[:sql].include?('achievement') && payload[:name] != 'SCHEMA'
        end
        get action, params: params
        expect(response).to have_http_status(:success)
        count
      ensure
        ActiveSupport::Notifications.unsubscribe(counter)
      end

      it 'links only public profiles and reads the settings once, whatever the number of users' do
        Achievement.create!(type: 'FirstLoveAchievement', user: user, notified_at: Time.current)
        queries(:leaderboard) # Some lookups happen only once for each process.
        few = queries(:leaderboard)
        public_user, private_user = %w[public private].map do |name|
          other = User.create!(login: "synthetic-#{name}", firstname: name, lastname: 'Fixture',
            mail: "#{name}-row@example.test", status: User::STATUS_ACTIVE)
          Achievement.create!(type: 'FirstLoveAchievement', user: other)
          other
        end
        AchievementUserSetting.create!(user: public_user, public_profile: true)
        AchievementUserSetting.create!(user: private_user, public_profile: false)
        expect(queries(:leaderboard)).to eq(few)
        links = Nokogiri::HTML(response.body).css('.achievement_leaderboard a').map { |link| link['href'] }
        expect(links).to match_array([user, public_user].map { |account| "/achievements/#{account.id}" })
        expect(response.body).to include(private_user.name)
      end

      it 'shows the same total and points as before with one read of the settings' do
        AchievementSetting.create!(achievement_type: 'FirstLoveAchievement', custom_points: 42)
        Achievement.create!(type: 'FirstLoveAchievement', user: user, notified_at: Time.current)
        total = user.achievement_score.to_s
        settings = 0
        counter = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
          settings += 1 if payload[:sql].match?(/FROM ["`]achievement_settings["`]/)
        end
        get :index
        html = Nokogiri::HTML(response.body)
        expect(html.at_css('.score_value').text).to eq(total)
        expect(html.css('.achievement_entry.unlocked .achievement_points').map(&:text)).to eq(["42 #{I18n.t('achievement.points_unit')}"])
        expect(settings).to eq(1)
      ensure
        ActiveSupport::Notifications.unsubscribe(counter)
      end
    end

    it 'sorts multiple users by score descending' do
      other_user = User.find(3)
      Achievement.where(user_id: [user.id, other_user.id]).delete_all

      # Give user more points than other_user
      Achievement.create(type: 'FirstLoveAchievement', user: user)
      Achievement.create(type: 'CreateFirstIssueAchievement', user: user)
      Achievement.create(type: 'FirstLoveAchievement', user: other_user)
      AchievementUserSetting.create!(user: other_user, public_profile: true)

      get :leaderboard
      leaderboard = assigns(:leaderboard)
      scores = leaderboard.map { |e| e[:score] }
      expect(scores).to eq scores.sort.reverse
    end
  end

  describe 'GET #index (JSON)' do
    before do
      Setting.rest_api_enabled = '1'
      @token = Token.create!(user: user, action: 'api')
    end

    after do
      @token&.destroy
      Setting.rest_api_enabled = '0'
    end

    let(:api_params) { { key: @token.value } }

    it 'returns JSON with user achievements' do
      get :index, params: api_params, format: :json
      expect(response).to have_http_status(:success)
      expect(response.content_type).to include('application/json')
      json = JSON.parse(response.body)
      expect(json).to have_key('user')
      expect(json).to have_key('total_score')
      expect(json).to have_key('unlocked')
      expect(json).to have_key('locked')
    end

    it 'includes achievement details in locked list' do
      get :index, params: api_params, format: :json
      json = JSON.parse(response.body)
      locked = json['locked']
      expect(locked).to be_a(Array)
      expect(locked.first).to include('type', 'category', 'tier', 'points', 'tags')
    end

    it 'returns two distinct custom identities, excludes rule expressions, and preserves history when disabled' do
      attrs = { title: 'Custom test', description: 'Display text', event_name: 'issue.created',
        condition_json: '{"always":true}', enabled: true, points: 30 }
      first = CustomAchievementRule.create!(attrs)
      second = CustomAchievementRule.create!(attrs.merge(title: 'Second'))
      record = Achievement.create!(user: user, custom_achievement_rule: first)
      first.update!(enabled: false)
      get :index, params: api_params, format: :json
      json = JSON.parse(response.body)
      expect(json['unlocked']).to include(hash_including('type' => first.name, 'id' => record.id, 'points' => 30))
      expect(json['locked']).to include(hash_including('type' => second.name, 'title' => 'Second'))
      expect(response.body).not_to include('condition_json')
      expect(json['total_score']).to eq(user.achievement_score)
    end

    it 'includes unlocked achievements with timestamps' do
      Achievement.create(type: 'FirstLoveAchievement', user: user)
      get :index, params: api_params, format: :json
      json = JSON.parse(response.body)
      unlocked = json['unlocked']
      expect(unlocked.size).to be >= 1
      expect(unlocked.first).to include('unlocked_at', 'id')
    end
  end

  describe 'GET #show (JSON)' do
    before do
      Setting.rest_api_enabled = '1'
      @token = Token.create!(user: user, action: 'api')
    end

    after do
      @token&.destroy
      Setting.rest_api_enabled = '0'
    end

    let(:api_params) { { key: @token.value } }

    it 'returns JSON for own profile' do
      get :show, params: api_params.merge(id: user.id), format: :json
      expect(response).to have_http_status(:success)
      json = JSON.parse(response.body)
      expect(json['user']['id']).to eq(user.id)
    end

    it 'returns 403 for non-public profile' do
      other_user = User.find(3)
      get :show, params: api_params.merge(id: other_user.id), format: :json
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'GET #leaderboard (JSON)' do
    before do
      Setting.rest_api_enabled = '1'
      @token = Token.create!(user: user, action: 'api')
    end

    after do
      @token&.destroy
      Setting.rest_api_enabled = '0'
    end

    let(:api_params) { { key: @token.value } }

    it 'includes visible private-profile users in JSON' do
      Achievement.create!(type: 'FirstLoveAchievement', user: user)
      Achievement.create!(type: 'FirstLoveAchievement', user: User.find(3))
      get :leaderboard, params: api_params, format: :json
      ids = JSON.parse(response.body).fetch('leaderboard').map { |entry| entry.fetch('user').fetch('id') }
      expect(ids).to include(user.id, 3)
    end

    it 'excludes an opted-in user outside Redmine visibility in JSON' do
      Achievement.create!(type: 'FirstLoveAchievement', user: user)
      Role.update_all(users_visibility: 'members_of_visible_projects')
      hidden = User.create!(login: 'synthetic-json-outside', firstname: 'Outside', lastname: 'Fixture',
        mail: 'json-outside@example.test', status: User::STATUS_ACTIVE)
      Achievement.create!(type: 'FirstLoveAchievement', user: hidden)
      AchievementUserSetting.create!(user: hidden, public_profile: true)
      get :leaderboard, params: api_params, format: :json
      ids = JSON.parse(response.body).fetch('leaderboard').map { |entry| entry.fetch('user').fetch('id') }
      expect(ids).not_to include(hidden.id)
    end

    it 'returns JSON leaderboard with ranks' do
      Achievement.create(type: 'FirstLoveAchievement', user: user)
      get :leaderboard, params: api_params, format: :json
      expect(response).to have_http_status(:success)
      json = JSON.parse(response.body)
      expect(json).to have_key('leaderboard')
      expect(json['leaderboard']).to be_a(Array)
      entry = json['leaderboard'].first
      expect(entry).to include('rank', 'user', 'score', 'achievement_count')
    end
  end

  describe 'PATCH #update_visibility' do
    after { AchievementUserSetting.delete_all }

    it 'keeps forgery protection enabled for browser profile settings' do
      expect(described_class._process_action_callbacks.map(&:filter)).to include(:verify_authenticity_token)
      previous = described_class.allow_forgery_protection
      described_class.allow_forgery_protection = true
      patch :update_visibility, params: { public_profile: '1' }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(AchievementUserSetting.public_profile?(user)).to be(false)
    ensure
      described_class.allow_forgery_protection = previous
    end

    it 'creates setting and enables public profile' do
      patch :update_visibility, params: { public_profile: '1' }
      expect(AchievementUserSetting.public_profile?(user)).to be true
    end

    it 'disables public profile' do
      AchievementUserSetting.create!(user: user, public_profile: true)
      patch :update_visibility, params: { public_profile: '0' }
      expect(AchievementUserSetting.public_profile?(user)).to be false
    end

    it 'redirects to index with success notice' do
      patch :update_visibility, params: { public_profile: '1' }
      expect(response).to redirect_to(achievements_path)
      expect(flash[:notice]).to be_present
    end
  end
end
