require_relative '../spec_helper'

RSpec.describe PervokaAchievement::PluginDefinitions do
  let(:api) { PervokaAchievement::Api }
  let(:event) { 'sample_plugin.review.completed' }
  let(:always) { { 'always' => true } }

  before do
    allow(Redmine::Plugin).to receive(:installed?).and_call_original
    %w[sample_plugin other_plugin].each do |id|
      allow(Redmine::Plugin).to receive(:installed?).with(id).and_return(true)
    end
    api.define_event(event, fields: { 'approved' => 'boolean', 'lines' => 'number', 'note' => 'string' })
  end
  after { api.reset! }

  def define(key = 'sample_plugin:reviewer', **options)
    api.define_achievement(key, **{ event: event, condition: always }.merge(options))
  end

  it 'returns deeply frozen descriptors and treats an equal definition as the same one' do
    first = define(condition: { 'field' => 'approved', 'op' => 'eq', 'value' => true }, tags: [:skill])
    again = define(condition: { value: true, op: 'eq', field: 'approved' }, tags: ['skill'])
    expect(again).to equal(first)
    expect([first, first.key, first.tags, first.condition_json]).to all(be_frozen)
    same_event = api.define_event(event, fields: { note: 'string', lines: 'number', approved: 'boolean' })
    expect(same_event).to be_frozen
    expect(same_event.fields).to be_frozen
    expect(api.definition('sample_plugin:reviewer')).to equal(first)
  end

  it 'rejects a changed definition of an existing name' do
    define
    expect { define(points: 11) }.to raise_error(ArgumentError, /defined differently/)
    expect { api.define_event(event, fields: {}) }.to raise_error(ArgumentError, /defined differently/)
  end

  it 'keeps the 1.x defaults, including a nil target count' do
    definition = define
    expect(definition.target_count).to be_nil
    expect(definition.tags).to eq([])
    expect([definition.category, definition.tier, definition.points]).to eq([:general, :bronze, 10])
  end

  ['missing_plugin.a.b', 'sample_plugin.closed', 'issue.created', 'sample_plugin.a__b.c', 'Sample_plugin.a.b',
   "sample_plugin.a.b\n", "sample_plugin.a.#{'b' * 100}", nil, "sample_plugin.\xFF.b",
   'sample_plugin.a.b'.encode('UTF-16LE')].each do |name|
    it "rejects the event name #{name.inspect.truncate(40)}" do
      expect { api.define_event(name) }.to raise_error(ArgumentError)
    end
  end

  described_class::RESERVED_FIELDS.each do |field|
    it "reserves the field #{field}" do
      expect { api.define_event('sample_plugin.a.b', fields: { field => 'number' }) }.to raise_error(ArgumentError)
    end
  end

  it 'bounds fields, events per plugin and achievements per event' do
    fields = 33.times.to_h { |index| ["f#{index}", 'number'] }
    expect { api.define_event('sample_plugin.a.b', fields: fields) }.to raise_error(ArgumentError)
    49.times { |index| api.define_event("sample_plugin.bulk.e#{index}") }
    expect { api.define_event('sample_plugin.bulk.last') }.to raise_error(ArgumentError, /events per plugin/)
    50.times { |index| define("sample_plugin:a#{index}") }
    expect { define('sample_plugin:last') }.to raise_error(ArgumentError, /per event/)
  end

  it 'rejects invalid achievement options' do
    [{ event: 'sample_plugin.not.declared' }, { condition: { 'field' => 'other', 'op' => 'eq', 'value' => 1 } },
     { condition: '{"always":true}' }, { target_count: 0 }, { target_count: '5' }, { points: -1 }, { points: nil },
     { tier: :platinum }, { category: :other }, { tags: ['<b>'] }, { increment_field: 'lines' },
     { increment_field: 'note', target_count: 5 }, { increment_field: 'actor_id', target_count: 5 },
     { replaces: 'FirstLoveAchievement' }, { replaces: 'firstloveachievement' },
     { replaces: 'other_plugin:reviewer' }, { replaces: 'Achievement' }].each do |options|
      expect { define(**options) }.to raise_error(ArgumentError), options.inspect
    end
  end

  it 'allows a core event but not the event of another plugin' do
    expect(define(event: 'issue.closed').event_name).to eq('issue.closed')
    expect { define('other_plugin:reviewer') }.to raise_error(ArgumentError, /another plugin/)
  end

  it 'allows one definition per replaced type, ignoring letter case' do
    define(replaces: 'LegacyReviewAchievement')
    expect { define('other_plugin:x', event: 'issue.closed', replaces: 'LEGACYReviewAchievement') }
      .to raise_error(ArgumentError, /already replaced/)
  end

  it 'keeps administrator rules on core events in the model, not only in the editor' do
    rule = CustomAchievementRule.new(title: 'A', description: 'B', event_name: event, condition_json: '{"always":true}')
    expect(rule).not_to be_valid
    expect(rule.errors).to include(:event_name)
    expect(PervokaAchievement::RuleCatalog.ui).not_to have_key(event)
  end

  describe 'replacing a 1.x type' do
    let(:options) { { category: :social, tier: :gold, points: 30, tags: [:skill], target_count: 10 } }
    let(:user) { User.find_by(login: 'jsmith') || User.where(type: 'User').first }
    let(:reading) do
      ->(item) do
        [item.name, item.parameter_name, item.icon_name, item.locale_prefix(:title), item.category, item.tier,
         item.points, item.effective_points, item.tags, item.target_count]
      end
    end

    fixtures :users

    it 'reads exactly like the former class' do
      AchievementSetting.create!(achievement_type: 'LegacyReviewAchievement', custom_points: 44)
      definition = define(replaces: 'LegacyReviewAchievement', **options)
      expect(reading.call(definition)).to eq(
        ['LegacyReviewAchievement', 'legacy_review_achievement', 'legacy_review', 'achievement.legacy_review_achievement.title',
         :social, :gold, 30, 44, [:skill], 10]
      )
    end

    it 'refuses the types of the built-in achievements in any letter case' do
      %w[FirstLoveAchievement FIRSTLoveAchievement Achievement].each do |type|
        expect { define(replaces: type) }.to raise_error(ArgumentError, /built-in/), type
        expect { api.adopt_type!('sample_plugin:reviewer', type) }.to raise_error(ArgumentError, /built-in/), type
      end
      expect(AchievementIdentity.count).to eq(0)
    end

    it 'keeps awards readable but issues nothing until the type is adopted' do
      Achievement.insert_all!([{ user_id: user.id, type: 'LegacyReviewAchievement', created_at: Time.current, updated_at: Time.current }])
      award = Achievement.find_by!(user_id: user.id, type: 'LegacyReviewAchievement')
      definition = define(replaces: 'LegacyReviewAchievement', **options)
      expect(described_class.inactive_reason(definition)).to eq('identity_unbound')
      expect(Achievement.find(award.id).definition).to be_a(Achievement::ArchivedDefinition)
      expect(Achievement.new(user: user, type: 'LegacyReviewAchievement')).not_to be_valid

      api.adopt_type!('sample_plugin:reviewer', 'LegacyReviewAchievement')
      expect(described_class.inactive_reason(definition)).to be_nil
      expect(Achievement.find(award.id).definition).to equal(definition)
      expect(Achievement.find(award.id).achievement_key).to eq('sample_plugin:reviewer')
    end
  end
end
