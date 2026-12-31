require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe Achievement, type: :model do
  fixtures :users

  let(:user) { User.find(2) }
  let(:first_love) { described_class.definition_for_type('FirstLoveAchievement') }
  let(:rule) do
    CustomAchievementRule.create!(title: 'Rule', description: 'Test', event_name: 'issue.closed',
                                  condition_json: '{"always":true}')
  end

  before { allow(Mailer).to receive(:achievement_unlocked).and_return(double(deliver_later: nil)) }

  # Stored directly, as rows of an older version or of a removed plugin are.
  def store(type)
    described_class.insert_all!([{ user_id: user.id, type: type, created_at: Time.current, updated_at: Time.current }])
    described_class.order(:id).last
  end

  describe 'the identity of an award' do
    it 'is one known type or one custom rule' do
      expect(described_class.new(user: user, type: 'FirstLoveAchievement')).to be_valid
      expect(described_class.new(user: user, custom_achievement_rule: rule)).to be_valid
      expect(described_class.new(type: 'FirstLoveAchievement')).not_to be_valid
    end

    it 'refuses a new award with no identity, an unknown one, another letter case or two at once' do
      [nil, '', ' ', 'Achievement', 'GoneAchievement', 'firstloveachievement', 'FirstLoveAchievement ', 'User'].each do |type|
        expect(described_class.new(user: user, type: type)).not_to be_valid, type.inspect
      end
      expect(described_class.new(user: user, type: 'FirstLoveAchievement', custom_achievement_rule: rule)).not_to be_valid
      expect(described_class.new(user: user, custom_achievement_rule_id: 0)).not_to be_valid
    end

    it 'refuses to change an award to such an identity' do
      award = described_class.create!(user: user, type: 'FirstLoveAchievement')
      ['GoneAchievement', nil, 'FIRSTLoveAchievement'].each do |type|
        expect(described_class.find(award.id).update(type: type)).to be(false), type.inspect
      end
      expect(described_class.find(award.id).update(custom_achievement_rule: rule)).to be(false)
      expect(award.reload.type).to eq('FirstLoveAchievement')
    end

    it 'keeps odd historical awards readable, and lets them be marked as notified' do
      [nil, '', 'Achievement', 'GoneAchievement', 'firstloveachievement'].each do |type|
        award = store(type)
        expect(award).to be_instance_of(described_class)
        expect(described_class.text_for(award, :title)).to be_present
        expect(award.update(notified_at: Time.current)).to be(true), type.inspect
        expect(award.reload.type).to eq(type)
      end
    end
  end

  describe 'awards that nothing defines' do
    it 'scores them as v1.6 did' do
      expect([nil, ''].map { |type| described_class.known_score([store(type)]) }).to eq([10, 10])
      expect(%w[Achievement GoneAchievement].map { |type| described_class.known_score([store(type)]) }).to eq([0, 0])
      AchievementSetting.create!(achievement_type: 'Achievement', custom_points: 7)
      AchievementSetting.create!(achievement_type: 'GoneAchievement', custom_points: 3)
      expect(user.achievement_score).to eq(7 + 7 + 7 + 3)
    end

    it 'counts them by type, apart from everything that has a definition' do
      [nil, '', 'GoneAchievement', 'GoneAchievement', 'firstloveachievement'].each { |type| store(type) }
      described_class.create!(user: user, type: 'FirstLoveAchievement')
      described_class.create!(user: user, custom_achievement_rule: rule)
      expect(described_class.undefined_types).to eq(nil => 2, 'GoneAchievement' => 2, 'firstloveachievement' => 1)
    end
  end

  it 'refuses a subclass and says where the migration is described' do
    expect { Class.new(described_class) }
      .to raise_error(PervokaAchievement::LegacyInterface::Removed, %r{docs/V2_MIGRATION\.md})
  end

  describe '#effective_points of a definition' do
    it 'prefers the setting of an administrator' do
      expect(first_love.effective_points).to eq(first_love.points)
      setting = AchievementSetting.create!(achievement_type: 'FirstLoveAchievement', custom_points: 50)
      expect(first_love.effective_points).to eq(50)
      expect(first_love.effective_points('FirstLoveAchievement' => setting)).to eq(50)
      setting.update!(custom_points: nil)
      expect(first_love.effective_points).to eq(first_love.points)
    end
  end

  it 'offers the frozen lists of categories, tiers and tags' do
    expect(described_class.categories).to eq([:issue, :project, :wiki, :social, :general])
    expect(described_class.tiers).to eq([:bronze, :silver, :gold])
    expect(described_class.all_tags).to eq([:milestone, :exploratory, :fun, :skill, :teamwork])
    expect([described_class.categories, described_class.tiers, described_class.all_tags]).to all(be_frozen)
  end

  describe 'after a committed award' do
    after { PervokaAchievement::Api.reset! }

    it 'enqueues the mail and tells subscribers what was awarded' do
      payloads = []
      PervokaAchievement::Api.on(:achievement_unlocked) { |payload| payloads << payload }
      award = described_class.create!(user: user, type: 'FirstLoveAchievement')
      custom = described_class.create!(user: user, custom_achievement_rule: rule)
      expect(Mailer).to have_received(:achievement_unlocked).twice
      expect(payloads).to eq([
        { user: user, achievement: award, achievement_key: 'FirstLoveAchievement', achievement_definition: first_love },
        { user: user, achievement: custom, achievement_key: rule.name, achievement_definition: rule }
      ])
    end
  end
end
