require_relative '../spec_helper'

RSpec.describe PervokaAchievement::Api do
  fixtures :users

  let(:user) { User.find(2) }
  let(:award) { -> { Achievement.create!(user: user, type: 'FirstLoveAchievement') } }

  before { allow(Mailer).to receive(:achievement_unlocked).and_return(double(deliver_later: nil)) }
  after { described_class.reset! }

  describe '.on / .fire_event' do
    it 'delivers the event to every subscriber, also when one of them fails' do
      counts = [0, 0]
      described_class.on(:achievement_unlocked) { counts[0] += 1 }
      described_class.on(:achievement_unlocked) { raise 'boom' }
      described_class.on(:achievement_unlocked) { counts[1] += 1 }
      expect(&award).not_to raise_error
      expect(counts).to eq([1, 1])
    end

    it 'forgets subscribers on reset!' do
      calls = 0
      described_class.on(:achievement_unlocked) { calls += 1 }
      described_class.reset!
      award.call
      expect(calls).to eq(0)
    end
  end

  describe 'the 1.x interface that v2.0 removed' do
    let(:calls) do
      {
        'Api.award' => -> { described_class.award(:old, user) },
        'Api.increment_progress' => -> { described_class.increment_progress(:old, user, increment: 5) },
        'User#award' => -> { user.award('FirstLoveAchievement') },
        'Api.registered?' => -> { described_class.registered?(:old) },
        'Api.registered_keys' => -> { described_class.registered_keys }
      }
    end

    it 'stops a plugin that registers an achievement and points to the migration guide' do
      expect { described_class.register_achievement(:old, category: :social, target_count: 3) }
        .to raise_error(PervokaAchievement::LegacyInterface::Removed, %r{register_achievement.*docs/V2_MIGRATION\.md})
      expect(File).to exist(File.expand_path('../../docs/V2_MIGRATION.md', __dir__))
    end

    it 'awards nothing, never fails and logs each interface once, without the arguments' do
      logged = []
      allow(Rails.logger).to receive(:error) { |message| logged << message }
      results = nil
      expect { results = Array.new(2) { calls.transform_values(&:call) } }
        .not_to change { [Achievement.count, AchievementProgress.count] }
      expected = { 'Api.award' => nil, 'Api.increment_progress' => nil, 'User#award' => nil,
                   'Api.registered?' => false, 'Api.registered_keys' => [] }
      expect(results).to eq([expected, expected])
      expect(logged).to eq(calls.keys.map { |name| "PervokaAchievement legacy_call #{name} removed_in_v2" })
    end

    it 'neither uses the database nor notifies subscribers, because it can run inside a source transaction' do
      user
      seen = []
      subscribers = ['sql.active_record', /pervoka_achievement/].map do |name|
        ActiveSupport::Notifications.subscribe(name) { |event, *| seen << event }
      end
      calls.each_value(&:call)
      expect(seen).to eq([])
    ensure
      subscribers.each { |subscriber| ActiveSupport::Notifications.unsubscribe(subscriber) }
    end
  end

  # A static guard: nothing in the shipped code may award synchronously again.
  it 'has no achievement class and no synchronous award path left in the code' do
    root = File.expand_path('../..', __dir__)
    files = Dir[File.join(root, '{app,lib}/**/*.{rb,erb}')] - [File.join(root, 'lib/pervoka_achievement/legacy_inventory.rb')]
    expect(files.size).to be > 40
    source = files.to_h { |file| [file, File.read(file)] }
    forbidden = /<\s*(::)?Achievement\b|Class\.new\((::)?Achievement\b|check_conditions_for|check_achievement\b|increment_progress_for|registered_achievements|achievement_class\b|safe_constantize/
    expect(source.select { |_, text| text.match?(forbidden) }.keys).to eq([])
    creators = source.select { |_, text| text.match?(/Achievement\.create|achievements\.create/) }.keys.map { |file| File.basename(file) }
    expect(creators).to match_array(%w[builtin_rules.rb plugin_events.rb rule_engine.rb])
  end
end
