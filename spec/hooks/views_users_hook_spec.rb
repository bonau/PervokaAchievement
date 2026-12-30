require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe PervokaAchievement::Hooks::ViewsUsersHook do
  let(:hook) { described_class.instance }

  describe 'stylesheet injection' do
    it 'responds to view_layouts_base_html_head to inject CSS globally' do
      expect(hook).to respond_to(:view_layouts_base_html_head)
    end
  end

  describe 'toast notifications' do
    fixtures :users

    it 'responds to view_layouts_base_body_bottom' do
      expect(hook).to respond_to(:view_layouts_base_body_bottom)
    end

    it 'returns empty string when user is not logged in' do
      allow(User).to receive(:current).and_return(User.anonymous)
      expect(hook.view_layouts_base_body_bottom({})).to eq ''
    end

    it 'returns an empty shell only to a permitted user, including when no awards exist' do
      user = User.find(2)
      allow(User).to receive(:current).and_return(user)
      allow(user).to receive(:allowed_to?).with(:view_achievements, nil, global: true).and_return(true)
      Achievement.where(user_id: user.id, notified_at: nil).update_all(notified_at: Time.current)
      controller = double('layout controller')
      expect(controller).to receive(:render_to_string).with({ partial: 'hooks/achievement_toast',
        locals: { batch: { token: nil, notifications: [] }, notification_user_id: user.id } }).and_return('empty shell')
      expect(hook.view_layouts_base_body_bottom({ controller: controller })).to eq('empty shell')
    end
  end

  describe 'layout fallback' do
    fixtures :users
    it 'leases an unnotified own award without marking it delivered' do
      user = User.find(2)
      allow(User).to receive(:current).and_return(user)
      allow(user).to receive(:allowed_to?).with(:view_achievements, nil, global: true).and_return(true)
      award = Achievement.create!(type: 'FirstLoveAchievement', user: user)
      controller = double('layout controller')
      expect(controller).to receive(:render_to_string) do |args|
        expect(args[:locals][:batch][:notifications].map { |item| item[:id] }).to eq([award.id])
        expect(award.reload.notified_at).to be_nil
        expect(award.notification_claim_token).to eq(args[:locals][:batch][:token])
        'fallback'
      end
      expect(hook.view_layouts_base_body_bottom({ controller: controller })).to eq('fallback')
    end

    it 'omits the entire notification shell without the permission' do
      user = User.find(2)
      allow(User).to receive(:current).and_return(user)
      allow(user).to receive(:allowed_to?).with(:view_achievements, nil, global: true).and_return(false)
      expect(hook.view_layouts_base_body_bottom({})).to eq('')
    end
  end

  describe 'permission guard' do
    it 'checks :view_achievements permission in the profile partial' do
      # If the user's role has :view_achievements revoked, the profile
      # widget should not render. The partial must contain a permission
      # guard to prevent showing achievements to unauthorised users.
      partial_path = File.expand_path('../../app/views/hooks/_user_achievements.html.erb', __dir__)
      content = File.read(partial_path)
      expect(content).to include('view_achievements'),
        'profile partial should check :view_achievements permission'
    end
  end
end
