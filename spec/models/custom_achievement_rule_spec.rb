require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe CustomAchievementRule, type: :model do
  let(:attributes) { { title: '<b>Test award</b>', description: 'A test', event_name: 'issue.created',
    condition_json: '{"always":true}', points: 25 } }

  it 'stores plain metadata, a stable non-class key and a disabled initial rule' do
    rule = described_class.create!(attributes)
    expect(rule.title).to eq('Test award')
    expect(rule.name).to eq("CustomRule:#{rule.id}")
    expect(rule.enabled?).to be(false)
    expect(rule.first_enabled_at).to be_nil
    expect(Achievement.registered_achievements).not_to include(described_class)
  end

  it 'validates conditions and typed metadata server-side' do
    rule = described_class.new(attributes.merge(condition_json: '{"all":[]}', points: -1, target_count: 1001))
    expect(rule).not_to be_valid
    expect(rule.errors.attribute_names).to include(:condition_json, :points, :target_count)
    expect(described_class.new(attributes.merge(category: 'other', tier: 'other'))).not_to be_valid
  end

  it 'allows disabling an already corrupt rule but never re-enables it' do
    rule = described_class.create!(attributes.merge(enabled: true))
    rule.update_columns(condition_json: '{"not":null}')
    expect(rule.update(enabled: false)).to be(true)
    expect(rule.reload.update(enabled: true)).to be(false)
  end

  it 'allows draft changes, then seals event, condition and target permanently on enablement' do
    rule = described_class.create!(attributes)
    rule.update!(target_count: 3)
    rule.update!(enabled: true)
    first = rule.first_enabled_at
    expect(first).to be_present
    expect(rule.update(target_count: 5)).to be(false)
    rule.reload.update!(enabled: false)
    expect(rule.update(event_name: 'wiki.updated')).to be(false)
    rule.reload.update!(title: 'Renamed', enabled: true)
    expect(rule.first_enabled_at).to eq(first)
    expect(rule.enabled_at).to be >= first
    expect(rule.target_count).to eq(3)
  end
end
