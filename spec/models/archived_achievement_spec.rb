require_relative '../spec_helper'

RSpec.describe 'Historical achievement records', type: :model do
  fixtures :users

  it 'retains archived type, timestamp and explicit metadata without loading a missing class' do
    actor = User.find(2)
    saved_time = Time.current.change(usec: 0)
    Achievement.insert_all!([{ user_id: actor.id, type: 'RetiredSyntheticAchievement', created_at: saved_time, updated_at: saved_time }])
    record = actor.achievements.find_by!(type: 'RetiredSyntheticAchievement')
    expect(record).to be_instance_of(Achievement)
    expect(record.created_at).to eq(saved_time)
    expect(record.definition.name).to eq('RetiredSyntheticAchievement')
    expect(record.definition.effective_points).to be_nil
    expect(actor.achievement_score).to eq(0)
    AchievementSetting.create!(achievement_type: record.definition.name, custom_points: 17, custom_title: 'Archived fixture')
    expect(record.definition.effective_points).to eq(17)
    expect(Achievement.text_for(record, :title)).to eq('Archived fixture')
    expect(actor.achievement_score).to eq(17)
    expect(Achievement.find(record.id).type).to eq('RetiredSyntheticAchievement')
  end
end
