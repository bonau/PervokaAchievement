require_relative '../spec_helper'

RSpec.describe AchievementIdentity, type: :model do
  fixtures :users

  let(:api) { PervokaAchievement::Api }

  before do
    allow(Redmine::Plugin).to receive(:installed?).and_call_original
    allow(Redmine::Plugin).to receive(:installed?).with('sample_plugin').and_return(true)
  end

  it 'is idempotent for the same pair and permanent' do
    first = api.adopt_type!('sample_plugin:one', 'OldOneAchievement')
    expect(api.adopt_type!('sample_plugin:one', 'OldOneAchievement')).to eq(first)
    expect { first.update!(definition_key: 'sample_plugin:two') }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { first.destroy }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end

  it 'never reassigns a key or a type, also with other letter case' do
    api.adopt_type!('sample_plugin:one', 'OldOneAchievement')
    [%w[sample_plugin:two OldOneAchievement], %w[sample_plugin:two OLDOneAchievement],
     %w[sample_plugin:one OldTwoAchievement], %w[sample_plugin:one OLDOneAchievement]].each do |key, type|
      expect { api.adopt_type!(key, type) }.to raise_error(ArgumentError), "#{key} #{type}"
    end
    expect(described_class.bindings).to eq('sample_plugin:one' => 'OldOneAchievement')
  end

  it 'refuses built-in, namespaced and malformed types and plugins that are not installed' do
    ['FirstLoveAchievement', 'Achievement', 'sample_plugin:two', 'lowercase', "OldAchievement\n", nil].each do |type|
      expect { api.adopt_type!('sample_plugin:one', type) }.to raise_error(ArgumentError), type.inspect
    end
    expect { api.adopt_type!('absent_plugin:one', 'OldOneAchievement') }.to raise_error(ArgumentError)
  end

  it 'refuses a type whose stored history also has another letter case' do
    AchievementSetting.create!(achievement_type: 'OLDOneAchievement', enabled: false)
    expect { api.adopt_type!('sample_plugin:one', 'OldOneAchievement') }.to raise_error(ArgumentError, /letter case/)
    expect(api.adopt_type!('sample_plugin:one', 'OLDOneAchievement')).to be_persisted
  end
end
