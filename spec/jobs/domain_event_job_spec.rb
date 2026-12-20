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

  it 'ignores an event without a registered handler' do
    expect(User).not_to receive(:lock)
    described_class.perform_now('unexpected.event', facts)
  end
end
