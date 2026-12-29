require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe PervokaAchievement::DomainEventJob, type: :job do
  fixtures :users

  let(:user) { User.find(2) }
  let(:facts) { { 'actor_id' => user.id, 'notes_present' => true, 'notes_length' => 200 } }

  it 'uses the captured actor and comment facts, and does not duplicate awards on retry' do
    original_status = user.status
    2.times { described_class.perform_now('journal.created', facts) }
    expect(user.reload.status).to eq(original_status)
    expect(user.achievements.where(type: 'FirstCommentAchievement').count).to eq(1)
    expect(user.achievements.where(type: 'DetailedReporterAchievement').count).to eq(1)
  end

  it 'keeps the minimum length for detailed comments' do
    described_class.perform_now('journal.created', facts.merge('notes_length' => 199))
    expect(user.awarded?(FirstCommentAchievement)).to be(true)
    expect(user.awarded?(DetailedReporterAchievement)).to be(false)
  end

  it 'uses captured attachment eligibility and grants each award once even on retry' do
    attachment_facts = { 'actor_id' => user.id, 'image_in_project' => true, 'paperwork_eligible' => false }
    2.times { described_class.perform_now('attachment.saved', attachment_facts) }
    expect(user.achievements.where(type: 'AttachAPictureAchievement').count).to eq(1)
    expect(user.awarded?(PaperworkAchievement)).to be(false)

    paperwork_facts = attachment_facts.merge('image_in_project' => false, 'paperwork_eligible' => true)
    2.times { described_class.perform_now('attachment.saved', paperwork_facts) }
    expect(user.achievements.where(type: 'PaperworkAchievement').count).to eq(1)
  end

  it 'awards time and wiki achievements to the captured actor, not the current user' do
    other = User.find(1)
    allow(User).to receive(:current).and_return(other)
    payload = { 'actor_id' => user.id }
    2.times { described_class.perform_now('time_entry.created', payload) }
    2.times { described_class.perform_now('wiki.updated', payload) }

    expect(user.achievements.where(type: 'TimeTrackerAchievement').count).to eq(1)
    expect(user.achievements.where(type: 'WikiEditorAchievement').count).to eq(1)
    expect(other.awarded?(TimeTrackerAchievement)).to be(false)
    expect(other.awarded?(WikiEditorAchievement)).to be(false)
  end

  it 'evaluates fixed snapshot handlers and honors disabled achievements' do
    other = User.find(1)
    allow(User).to receive(:current).and_return(other)
    payload = { 'actor_id' => user.id }
    AchievementSetting.create!(achievement_type: 'BugHunterAchievement', enabled: false)
    2.times do
      described_class.perform_now('issue.created', payload.merge('first_issue' => true, 'bug' => true, 'multi_tracker' => true))
      described_class.perform_now('issue.closed', payload.merge('speed_runner' => false, 'early_bird' => true,
        'long_haul' => true, 'priority_expert' => true))
      described_class.perform_now('issue.saved', payload.merge('night_owl' => true, 'weekend_warrior' => true))
    end
    %w[CreateFirstIssueAchievement MultiTrackerAchievement ResolveFirstIssueAchievement EarlyBirdAchievement
       LongHaulAchievement NightOwlAchievement WeekendWarriorAchievement].each do |type|
      expect(user.achievements.where(type: type).count).to eq(1)
      expect(other.achievements.where(type: type)).to be_empty
    end
    expect(user.awarded?(BugHunterAchievement)).to be(false)
    expect(user.awarded?(SpeedRunnerAchievement)).to be(false)
    expect(user.awarded?(PriorityExpertAchievement)).to be(false)
  end

  it 'retries transient evaluation failures instead of silently losing the event' do
    previous = described_class.queue_adapter
    adapter = ActiveJob::QueueAdapters::TestAdapter.new
    described_class.queue_adapter = adapter
    failure = ActiveRecord::Deadlocked.new('synthetic transient error')
    allow(PervokaAchievement::BuiltinRules).to receive(:award).and_wrap_original do |method, seed, actor|
      raise failure if seed.legacy_type == 'DetailedReporterAchievement'
      method.call(seed, actor)
    end
    described_class.perform_now('journal.created', facts)
    expect(adapter.enqueued_jobs.size).to eq(1)
    retry_job = adapter.enqueued_jobs.first
    expect(retry_job[:job]).to eq(described_class)
    expect(user.achievements).to be_empty
    allow(PervokaAchievement::BuiltinRules).to receive(:award).and_call_original
    ActiveJob::Base.execute(retry_job)
    described_class.perform_now('journal.created', facts)
    expect(user.achievements.where(type: 'FirstCommentAchievement').count).to eq(1)
  ensure
    described_class.queue_adapter = previous
  end

  it 'ignores an event without a registered handler' do
    expect(User).not_to receive(:lock)
    described_class.perform_now('unexpected.event', facts)
  end
end
