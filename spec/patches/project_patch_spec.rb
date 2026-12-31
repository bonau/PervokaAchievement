require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe PervokaAchievement::Patches::ProjectPatch, type: :model do
  fixtures :users, :projects
  let(:project) { Project.find(1) }
  let(:user) { User.find(2) }
  let(:other) { User.find(1) }
  let(:events) { [] }

  before do
    User.current = user
    allow(PervokaAchievement::DomainEventJob).to receive(:perform_later) { |name, facts| events << [name, facts] }
  end
  after { User.current = nil }

  it 'preserves the original return and captures committed transitions for separate actors' do
    expect(project.close).to be_truthy
    expect(project.reload.status).to eq(Project::STATUS_CLOSED)
    User.current = other
    expect(project.reopen).to be_truthy
    expect(project.reload.status).to eq(Project::STATUS_ACTIVE)
    expect(events.map(&:first)).to eq(%w[project.closed project.reopened])
    expect(events.map { |_, facts| facts['actor_id'] }).to eq([user.id, other.id])
    2.times { events.each { |name, facts| PervokaAchievement::DomainEventJob.perform_now(name, facts) } }
    expect(user.achievements.where(type: 'CloseProjectAchievement').count).to eq(1)
    expect(other.achievements.where(type: 'ItMustBeKiddingAchievement').count).to eq(1)
    expect(user.awarded?('ItMustBeKiddingAchievement')).to be(false)
    expect(other.awarded?('CloseProjectAchievement')).to be(false)
  end

  it 'does not publish an operation rolled back by its caller' do
    Project.transaction(requires_new: true) do
      project.close
      expect(events).to be_empty
      raise ActiveRecord::Rollback
    end
    expect(events).to be_empty
    expect(project.reload.status).to eq(Project::STATUS_ACTIVE)
  end
end
