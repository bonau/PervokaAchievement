require_relative '../spec_helper'

RSpec.describe FirstAchievementOccurrence, type: :model do
  fixtures :users

  it 'records the first observable event only once per actor and kind' do
    expect(described_class.observe(2, 'issue.created') { true }).to eq(true)
    expect(described_class.observe(2, 'issue.created') { raise 'already observed' }).to eq(false)
    expect(described_class.observe(2, 'issue.assigned') { false }).to eq(false)
    expect(described_class.observe(2, 'issue.assigned') { true }).to eq(false)
    expect(described_class.observe(1, 'issue.created') { true }).to eq(true)
  end

  it 'does not retain observations when the source transaction rolls back' do
    described_class.transaction(requires_new: true) do
      expect(described_class.observe(2, 'issue.created') { true }).to eq(true)
      raise ActiveRecord::Rollback
    end
    expect(described_class.observe(2, 'issue.created') { true }).to eq(true)
  end
end
