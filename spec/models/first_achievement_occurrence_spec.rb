require_relative '../spec_helper'

RSpec.describe FirstAchievementOccurrence, type: :model do
  fixtures :users

  let(:t) { Time.utc(2026, 12, 25, 12, 0, 0, 123456) }
  let(:a) { SecureRandom.uuid }
  let(:b) { SecureRandom.uuid }

  def resolve(id, time, eligible, kind: 'issue.created')
    User.transaction do
      User.lock.find(2)
      described_class.resolve(2, kind, id, time, eligible)
    end
  end

  it 'claims one candidate, retains it on replay, and denies later candidates' do
    expect(resolve(a, t, true)).to eq(true)
    expect(resolve(b, t + 1.second, true)).to eq(false)
    expect(resolve(a, t, true)).to eq(true)
    expect(resolve(b, t, true, kind: 'issue.assigned')).to eq(true)
  end

  it 'allows an earlier candidate after a later non-first event in a reordered queue' do
    expect(resolve(b, t + Rational(1, 1_000_000), false)).to eq(false)
    expect(resolve(a, t, true)).to eq(true)
    expect(resolve(a, t, true)).to eq(true)
    expect(described_class.find_by!(user_id: 2, event_kind: 'issue.created').earliest_nonfirst_at).to eq(t + Rational(1, 1_000_000))
  end

  it 'refuses candidates at or after the earliest known non-first event' do
    expect(resolve(b, t, false)).to eq(false)
    expect(resolve(a, t + Rational(1, 1_000_000), true)).to eq(false)
    expect(resolve(a, t, true)).to eq(false)
    expect(resolve(SecureRandom.uuid, t - Rational(1, 1_000_000), false)).to eq(false)
    expect(resolve(a, t - Rational(1, 1_000_000), true)).to eq(false)
  end

  it 'preserves historical markers and treats unavailable history as unknown' do
    described_class.create!(user_id: 2, event_kind: 'issue.created', token: a)
    expect(resolve(b, t, true)).to eq(false)
    expect(resolve(a, t, nil, kind: 'issue.assigned')).to be_nil
    expect(described_class.where(user_id: 2, event_kind: 'issue.assigned')).to be_empty
  end

  it 'does not write a source marker and rolls back worker observations atomically' do
    expect(described_class.candidate { true }).to eq(true)
    expect(described_class.where(user_id: 2)).to be_empty
    described_class.transaction(requires_new: true) do
      expect(resolve(a, t, true)).to eq(true)
      raise ActiveRecord::Rollback
    end
    expect(resolve(b, t, true)).to eq(true)
  end
end
