require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe PervokaAchievement::Patches::UserPatch, type: :model do
  fixtures :users

  let(:user) { User.find(2) }

  describe 'associations' do
    it 'adds has_many :achievements' do
      expect(user).to respond_to(:achievements)
    end
  end

  describe '#awarded?' do
    before { user.achievements.where(type: 'FirstLoveAchievement').destroy_all }

    it 'is defined on User' do
      expect(user).to respond_to(:awarded?)
    end

    it 'returns false when the user has not been awarded' do
      expect(user.awarded?('FirstLoveAchievement')).to be false
    end

    it 'returns true when the user has been awarded' do
      Achievement.create(type: 'FirstLoveAchievement', user: user)
      expect(user.awarded?('FirstLoveAchievement')).to be true
      expect(user.awarded?(Achievement.definition_for_type('FirstLoveAchievement'))).to be true
      expect(user.awarded?(Achievement.definition_for_type('CloseProjectAchievement'))).to be false
    end

    it 'asks for a custom rule by its foreign key' do
      rules = %w[A B].map do |title|
        CustomAchievementRule.create!(title: title, description: 'Test', event_name: 'issue.closed', condition_json: '{"always":true}')
      end
      Achievement.create!(user: user, custom_achievement_rule: rules.first)
      expect(rules.map { |rule| user.awarded?(rule) }).to eq([true, false])
    end

    it 'does not take a built-in award for a custom rule that is not saved' do
      Achievement.create!(type: 'FirstLoveAchievement', user: user)
      rule = CustomAchievementRule.create!(title: 'A', description: 'Test', event_name: 'issue.closed', condition_json: '{"always":true}')
      Achievement.create!(user: user, custom_achievement_rule: rule)
      expect(user.awarded?(CustomAchievementRule.new)).to be(false)
      expect(user.awarded?(CustomAchievementRule.new { |copy| copy.id = rule.id })).to be(false)
      expect(user.awarded?(CustomAchievementRule.find(rule.id))).to be(true)
    end
  end

  describe '#achievement_score' do
    before { user.achievements.destroy_all }

    it 'is defined on User' do
      expect(user).to respond_to(:achievement_score)
    end

    it 'returns 0 when user has no achievements' do
      expect(user.achievement_score).to eq 0
    end

    it 'sums effective points for all achievements' do
      Achievement.create(type: 'FirstLoveAchievement', user: user)
      Achievement.create(type: 'CreateFirstIssueAchievement', user: user)
      expect(user.achievement_score).to eq(
        %w[FirstLoveAchievement CreateFirstIssueAchievement].sum { |type| Achievement.definition_for_type(type).effective_points }
      )
    end

    it 'respects custom points from AchievementSetting' do
      Achievement.create(type: 'FirstLoveAchievement', user: user)
      AchievementSetting.create!(achievement_type: 'FirstLoveAchievement', custom_points: 99)
      expect(user.achievement_score).to eq 99
      AchievementSetting.where(achievement_type: 'FirstLoveAchievement').delete_all
    end
  end
end
