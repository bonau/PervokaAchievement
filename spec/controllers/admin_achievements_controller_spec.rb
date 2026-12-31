require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe AdminAchievementsController, type: :controller do
  fixtures :users

  let(:admin) { User.find(1) }
  let(:non_admin) { User.find(2) }

  after { AchievementSetting.delete_all }

  describe 'GET #index' do
    context 'as admin' do
      before do
        request.session[:user_id] = admin.id
        User.current = admin
      end

      after { User.current = nil }

      it 'returns success' do
        get :index
        expect(response).to have_http_status(:success)
      end

      it 'assigns @definitions' do
        get :index
        expect(assigns(:definitions)).to be_a(Array)
        expect(assigns(:definitions)).to include(Achievement.definition_for_type('CreateFirstIssueAchievement'))
      end

      it 'assigns @settings as a hash indexed by achievement_type' do
        AchievementSetting.create!(achievement_type: 'CreateFirstIssueAchievement', enabled: false)
        get :index
        settings = assigns(:settings)
        expect(settings).to be_a(Hash)
        expect(settings['CreateFirstIssueAchievement']).to be_a(AchievementSetting)
      end

      context 'with awards that nothing defines' do
        render_views

        it 'lists them apart from the editable achievements, with their number' do
          now = Time.current
          rows = [nil, 'Achievement', 'GoneAchievement', 'GoneAchievement', '<b>x</b>'].map do |type|
            { user_id: admin.id, type: type, created_at: now, updated_at: now }
          end
          Achievement.insert_all!(rows)
          Achievement.create!(user: admin, type: 'FirstLoveAchievement')
          get :index
          expect(assigns(:undefined_types)).to eq(nil => 1, 'Achievement' => 1, 'GoneAchievement' => 2, '<b>x</b>' => 1)
          expect(response.body).to include('undefined-achievement-types', '&lt;b&gt;x&lt;/b&gt;: 1')
          expect(response.body).not_to include('settings[GoneAchievement]')
        end
      end

      it 'uses the admin layout' do
        get :index
        expect(response).to render_template(layout: 'admin')
      end
    end

    context 'as non-admin' do
      before do
        request.session[:user_id] = non_admin.id
        User.current = non_admin
      end

      after { User.current = nil }

      it 'returns 403 forbidden' do
        get :index
        expect(response).to have_http_status(:forbidden)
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
  end

  describe 'PATCH #bulk_update' do
    before do
      request.session[:user_id] = admin.id
      User.current = admin
    end

    after { User.current = nil }

    it 'keeps forgery protection enabled for the browser settings form' do
      expect(described_class._process_action_callbacks.map(&:filter)).to include(:verify_authenticity_token)
      previous = described_class.allow_forgery_protection
      described_class.allow_forgery_protection = true
      expect do
        patch :bulk_update, params: { settings: { 'CreateFirstIssueAchievement' => { enabled: '0' } } }
      end.not_to change(AchievementSetting, :count)
      expect(response).to have_http_status(:unprocessable_entity)
    ensure
      described_class.allow_forgery_protection = previous
    end

    # MySQL has room for one spelling of a type only, PostgreSQL for both.
    it 'saves a real choice although an old setting differs only in letter case' do
      odd = AchievementSetting.create!(achievement_type: 'createfirstissueachievement', enabled: false, custom_points: 77)
      definition = Achievement.definition_for_type('CreateFirstIssueAchievement')
      save = lambda do |**attributes|
        patch :bulk_update, params: { settings: { definition.name => { enabled: '1', custom_points: '' }.merge(attributes) } }
      end
      save.call
      expect(odd.reload.attributes.values_at('achievement_type', 'enabled', 'custom_points'))
        .to eq(['createfirstissueachievement', false, 77])
      save.call(custom_points: '30')
      expect(definition.effective_points).to eq(30)
      expect(AchievementSetting.enabled?(definition)).to be(true)
      save.call(enabled: '0', custom_points: '30')
      expect(AchievementSetting.enabled?(definition)).to be(false)

      # The old award in that spelling loses its points on MySQL, where the row moved.
      moved = AchievementSetting.connection.adapter_name.match?(/mysql|trilogy/i)
      old_award = Achievement.new(user: admin, type: 'createfirstissueachievement')
      expect(old_award.definition.effective_points).to eq(moved ? nil : 77)
      expect(AchievementSetting.count).to eq(moved ? 1 : 2)
    end

    it 'creates new setting rows' do
      expect {
        patch :bulk_update, params: {
          settings: {
            'CreateFirstIssueAchievement' => {
              enabled: '1',
              custom_title: 'New Title',
              custom_description: '',
              custom_quote: ''
            }
          }
        }
      }.to change { AchievementSetting.count }.by(1)

      setting = AchievementSetting.find_by(achievement_type: 'CreateFirstIssueAchievement')
      expect(setting.enabled?).to be true
      expect(setting.custom_title).to eq 'New Title'
    end

    it 'updates existing setting rows' do
      AchievementSetting.create!(
        achievement_type: 'CreateFirstIssueAchievement',
        enabled: true,
        custom_title: 'Old Title'
      )

      patch :bulk_update, params: {
        settings: {
          'CreateFirstIssueAchievement' => {
            enabled: '0',
            custom_title: 'Updated Title',
            custom_description: '',
            custom_quote: ''
          }
        }
      }

      setting = AchievementSetting.find_by(achievement_type: 'CreateFirstIssueAchievement')
      expect(setting.enabled?).to be false
      expect(setting.custom_title).to eq 'Updated Title'
    end

    it 'preserves every stored text byte when an unchanged decoded settings page is submitted' do
      setting = AchievementSetting.create!(achievement_type: 'CreateFirstIssueAchievement', enabled: true,
                                           custom_title: 'R&D', custom_description: 'a < b', custom_quote: 'Safe')
      # Simulate historical encoded text, including tags represented as text.
      setting.update_columns(custom_title: 'Use &lt;code&gt;', custom_description: 'R&amp;D',
                             custom_quote: 'a &lt; b')
      original = setting.reload.attributes.slice('custom_title', 'custom_description', 'custom_quote', 'updated_at')
      patch :bulk_update, params: { settings: { setting.achievement_type => {
        enabled: '1', custom_points: '', custom_title: 'Use <code>',
        custom_description: 'R&D', custom_quote: 'a < b'
      } } }
      expect(setting.reload.attributes.slice(*original.keys)).to eq(original)

      patch :bulk_update, params: { settings: { setting.achievement_type => {
        enabled: '1', custom_points: '20', custom_title: 'Use <code>',
        custom_description: 'Changed <b>text</b>', custom_quote: 'a < b'
      } } }
      expect(setting.reload.custom_title).to eq('Use &lt;code&gt;')
      expect(setting.custom_description).to eq('Changed text')
      expect(setting.custom_quote).to eq('a &lt; b')
    end

    it 'saves custom_points when provided' do
      patch :bulk_update, params: {
        settings: {
          'CreateFirstIssueAchievement' => {
            enabled: '1',
            custom_points: '50',
            custom_title: '',
            custom_description: '',
            custom_quote: ''
          }
        }
      }

      setting = AchievementSetting.find_by(achievement_type: 'CreateFirstIssueAchievement')
      expect(setting.custom_points).to eq 50
    end

    it 'clears custom_points when blank is submitted' do
      AchievementSetting.create!(
        achievement_type: 'CreateFirstIssueAchievement',
        custom_points: 50
      )

      patch :bulk_update, params: {
        settings: {
          'CreateFirstIssueAchievement' => {
            enabled: '1',
            custom_points: '',
            custom_title: '',
            custom_description: '',
            custom_quote: ''
          }
        }
      }

      setting = AchievementSetting.find_by(achievement_type: 'CreateFirstIssueAchievement')
      expect(setting.custom_points).to be_nil
    end

    it 'clears custom text when blank is submitted' do
      AchievementSetting.create!(
        achievement_type: 'CreateFirstIssueAchievement',
        custom_title: 'Old Title'
      )

      patch :bulk_update, params: {
        settings: {
          'CreateFirstIssueAchievement' => {
            enabled: '1',
            custom_title: '',
            custom_description: '',
            custom_quote: ''
          }
        }
      }

      setting = AchievementSetting.find_by(achievement_type: 'CreateFirstIssueAchievement')
      expect(setting.custom_title).to be_nil
    end

    it 'rejects invalid values and unknown types without saving any row or showing success' do
      setting = AchievementSetting.create!(achievement_type: 'CreateFirstIssueAchievement', custom_points: 50)
      [
        ['FirstLoveAchievement', { custom_points: '2147483648' }],
        ['FirstLoveAchievement', { custom_points: '1.5' }],
        ['FirstLoveAchievement', { custom_points: '-1' }],
        ['FirstLoveAchievement', { custom_title: 'a' * 256 }],
        ['FirstLoveAchievement', { custom_title: '&' * 255 }],
        ['UnregisteredAchievement', { custom_points: '5' }],
        ['firstloveachievement', { custom_points: '5' }],
        ['FirstLoveAchievement', { custom_title: { nested: 'invalid' } }]
      ].each do |type, changes|
        patch :bulk_update, params: { settings: {
          setting.achievement_type => { enabled: '0', custom_points: '10' },
          type => { enabled: '1' }.merge(changes)
        } }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response).to render_template(:index)
        expect(flash[:error]).to be_present
        expect(flash[:notice]).to be_nil
        expect(setting.reload.attributes.values_at('enabled', 'custom_points')).to eq([true, 50])
        expect(AchievementSetting.count).to eq(1)
      end
    end

    context 'rendered invalid form' do
      render_views

      it 'names the invalid achievement and field, retains submitted values safely, and rolls back all settings' do
        setting = AchievementSetting.create!(achievement_type: 'CreateFirstIssueAchievement', custom_points: 50)
        submitted_title = '<b>Draft</b> & "quote"'
        patch :bulk_update, params: { settings: {
          setting.achievement_type => { enabled: '0', custom_points: '10', custom_title: submitted_title },
          'FirstLoveAchievement' => { enabled: '1', custom_points: 'abc' }
        } }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(flash[:error]).to include(I18n.t(:label_achievement_points), I18n.t('achievement.first_love_achievement.title'))
        html = Nokogiri::HTML(response.body)
        expect(html.at_css('input[name="settings[FirstLoveAchievement][custom_points]"]')['value']).to eq('abc')
        expect(html.at_css('input[name="settings[FirstLoveAchievement][custom_points]"]')['aria-invalid']).to eq('true')
        title = html.at_css('input[name="settings[CreateFirstIssueAchievement][custom_title]"]')
        expect(title['value']).to eq(submitted_title)
        expect(title['maxlength']).to eq('255')
        expect(html.at_css('input[type="checkbox"][name="settings[CreateFirstIssueAchievement][enabled]"]')['checked']).to be_nil
        expect(setting.reload.attributes.values_at('custom_points', 'enabled', 'custom_title')).to eq([50, true, nil])
        expect(AchievementSetting.count).to eq(1)
      end

      it 'names the field when a model validation rejects stored text length' do
        patch :bulk_update, params: { settings: {
          'FirstLoveAchievement' => { enabled: '1', custom_title: '&' * 255 }
        } }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(flash[:error]).to include(I18n.t(:label_achievement_custom_title))
        expect(assigns(:invalid_field)).to eq(:custom_title)
      end
    end

    it 'accepts the maximum valid point value and preserves an unmodified legacy value' do
      setting = AchievementSetting.create!(achievement_type: 'CreateFirstIssueAchievement', custom_points: 50)
      patch :bulk_update, params: { settings: { setting.achievement_type => { enabled: '1', custom_points: '2147483647' } } }
      expect(setting.reload.custom_points).to eq(2_147_483_647)
      setting.update_columns(custom_points: -2)
      patch :bulk_update, params: { settings: { setting.achievement_type => { enabled: '0', custom_points: '-2' } } }
      expect(setting.reload.custom_points).to eq(-2)
      expect(setting.enabled).to be(false)
    end

    it 'redirects to index with success notice' do
      patch :bulk_update, params: {
        settings: {
          'CreateFirstIssueAchievement' => {
            enabled: '1',
            custom_title: '',
            custom_description: '',
            custom_quote: ''
          }
        }
      }

      expect(response).to redirect_to(admin_achievements_path)
      expect(flash[:notice]).to be_present
    end

    context 'as non-admin' do
      before do
        request.session[:user_id] = non_admin.id
        User.current = non_admin
      end

      it 'returns 403 forbidden' do
        patch :bulk_update, params: { settings: {} }
        expect(response).to have_http_status(:forbidden)
      end
    end
  end
end
