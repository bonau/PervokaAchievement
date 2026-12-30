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
   "sample_plugin.a.b\n", "sample_plugin.a.#{'b' * 100}", nil].each do |name|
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

  it 'does not change what the 1.x registry queries report' do
    define
    expect(api.registered?(:reviewer)).to be(false)
    expect(api.registered_keys).to eq([])
    expect(Achievement.registered_class_for('sample_plugin:reviewer')).to be_nil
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

    def unregister(klass)
      Achievement.registered_achievements.delete(klass)
      api.external_achievements.delete_if { |_, value| value == klass }
      Object.send(:remove_const, klass.name)
    end

    it 'reads exactly like the former class once it is adopted' do
      klass = api.register_achievement(:legacy_review, **options)
      expected = reading.call(klass)
      definition = define(replaces: 'LegacyReviewAchievement', **options)
      expect(reading.call(definition)).to eq(expected)
    end

    [:class_first, :definition_first].each do |order|
      it "lets a registered class win with #{order}" do
        steps = [-> { api.register_achievement(:legacy_review) }, -> { define(replaces: 'LegacyReviewAchievement') }]
        steps.reverse! if order == :definition_first
        steps.each(&:call)
        api.adopt_type!('sample_plugin:reviewer', 'LegacyReviewAchievement')
        definition = api.definition('sample_plugin:reviewer')
        expect(described_class.inactive_reason(definition)).to eq('legacy_class_present')
        expect(Achievement.issuer_for('LegacyReviewAchievement')).to eq(LegacyReviewAchievement)
      end
    end

    # MySQL compares these names without case, so both would share one history.
    [:class_first, :definition_first, :hand_written].each do |order|
      it "lets a class win whose name differs only in letter case with #{order}" do
        written = Class.new(Achievement) { define_singleton_method(:target_count) { 10 } } if order == :hand_written
        steps = [-> { written ? stub_const('LegacyReviewAchievement', written) : api.register_achievement(:legacy_review, **options) },
                 -> { define(replaces: 'LEGACYReviewAchievement', **options) }]
        steps.reverse! if order == :definition_first
        steps.each(&:call)
        expect { api.adopt_type!('sample_plugin:reviewer', 'LEGACYReviewAchievement') }.to raise_error(ArgumentError, /letter case/)
        # Also when the ownership was recorded before the class came back.
        AchievementIdentity.adopt!('sample_plugin:reviewer', 'LEGACYReviewAchievement')
        definition = api.definition('sample_plugin:reviewer')
        expect(described_class.inactive_reason(definition)).to eq('legacy_class_present')
        expect(described_class.effective_keys(event)).to eq([])

        actor = User.find(2)
        # Even a packet that names the definition must not award.
        PervokaAchievement::DomainEventJob.perform_now(event, {
          'actor_id' => actor.id, 'subject_id' => 1, 'occurred_at' => Time.current.utc.iso8601(6), 'schema_version' => 4,
          'event_id' => SecureRandom.uuid, 'plugin_definitions' => ['sample_plugin:reviewer'],
          'approved' => true, 'lines' => 1, 'note' => ''
        })
        expect(AchievementProgress.where(user_id: actor.id)).to be_empty
        LegacyReviewAchievement.increment_progress_for(actor, increment: 10)
        expect(actor.achievements.pluck(:type)).to include('LegacyReviewAchievement')
        expect(AchievementProgress.find_by!(user_id: actor.id).achievement_type).to eq('LegacyReviewAchievement')
        expect(actor.achievements.reload.find { |award| award.type == 'LegacyReviewAchievement' }.definition).to eq(LegacyReviewAchievement)
      ensure
        Achievement.registered_achievements.delete(written) if written
      end
    end

    it 'lets a hand-written subclass win too' do
      klass = Class.new(Achievement)
      stub_const('HandWrittenReviewAchievement', klass)
      definition = define(replaces: 'HandWrittenReviewAchievement')
      expect(described_class.inactive_reason(definition)).to eq('legacy_class_present')
    ensure
      Achievement.registered_achievements.delete(klass)
    end

    it 'keeps awards readable but issues nothing until the type is adopted' do
      klass = api.register_achievement(:legacy_review, **options)
      award = klass.create!(user: user)
      unregister(klass)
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
