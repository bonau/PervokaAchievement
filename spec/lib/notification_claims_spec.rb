require_relative '../spec_helper'

RSpec.describe PervokaAchievement::NotificationClaims do
  fixtures :users
  let(:actor) { User.find(2) }
  let(:other) { User.find(1) }
  let(:now) { Time.current.change(usec: 0) }

  before { allow(Mailer).to receive(:achievement_unlocked).and_return(double(deliver_later: nil)) }

  it 'keeps historical notified_at and retries any winning response that never reached the browser' do
    old = Achievement.create!(type: 'FirstLoveAchievement', user: actor, notified_at: now - 1.day)
    pending = Achievement.create!(type: 'CreateFirstIssueAchievement', user: actor)
    other_award = Achievement.create!(type: 'FirstLoveAchievement', user: other)
    lost = described_class.claim(actor, now: now)
    expect(lost[:notifications].map { |entry| entry[:id] }).to eq([pending.id])
    expect(pending.reload.notified_at).to be_nil
    expect(described_class.claim(actor, now: now + 1.second)[:notifications]).to be_empty
    recovered = described_class.claim(actor, now: now + described_class::LEASE + 1.second)
    expect(recovered[:notifications].map { |entry| entry[:id] }).to eq([pending.id])
    expect(recovered[:token]).not_to eq(lost[:token])
    expect(described_class.acknowledge(actor, lost[:token], now: now + 35.seconds)).to eq(0)
    expect(described_class.acknowledge(other, recovered[:token], now: now + 35.seconds)).to eq(0)
    expect(described_class.acknowledge(actor, recovered[:token], now: now + 35.seconds)).to eq(1)
    expect(described_class.acknowledge(actor, recovered[:token], now: now + 36.seconds)).to eq(0)
    expect(pending.reload.notified_at).to eq(now + 35.seconds)
    expect(old.reload.notified_at).to eq(now - 1.day)
    expect(other_award.reload.notified_at).to be_nil
    expect(other_award.notification_claim_token).to be_nil
    expect(described_class.claim(actor, now: now + 60.seconds)[:notifications]).to be_empty
  end

  it 'bounds each batch and preserves later queued notifications' do
    %w[FirstLoveAchievement CreateFirstIssueAchievement ResolveFirstIssueAchievement TimeTrackerAchievement].each do |type|
      Achievement.create!(type: type, user: actor)
    end
    first = described_class.claim(actor, now: now)
    expect(first[:notifications].size).to eq(described_class::BATCH_SIZE)
    described_class.acknowledge(actor, first[:token], now: now)
    later = described_class.claim(actor, now: now)
    expect(later[:notifications].size).to eq(1)
    expect(later[:notifications].map { |e| e[:id] } & first[:notifications].map { |e| e[:id] }).to be_empty
  end
end
