require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe PervokaAchievement::Patches::MemberPatch, type: :model do
  fixtures :users, :projects, :roles, :members, :member_roles, :enabled_modules
  let(:user) { User.find(2) }
  let(:events) { [] }
  before do
    allow(PervokaAchievement::DomainEventJob).to receive(:perform_later) { |name, facts| events << [name, facts] }
  end

  it 'retains the explicit check' do
    member = Member.new
    expect(TeamPlayerAchievement).to receive(:check_conditions_for).with(member)
    member.check_achievement
  end

  it 'captures active membership eligibility for the principal before a later removal' do
    actor = User.find(1)
    User.current = actor
    # Use a synthetic participant with exactly two existing active memberships.
    participant = User.create!(login: 'achievement_member', firstname: 'Test',
                               lastname: 'Participant', mail: 'achievement_member@example.test',
                               password: 'TestPassword123!', password_confirmation: 'TestPassword123!')
    active = Project.where(status: Project::STATUS_ACTIVE).limit(3).to_a
    expect(active.length).to eq(3)
    memberships = active.map { |project| Member.create!(user: participant, project: project, role_ids: [Role.first.id]) }
    recorded = events.select { |name, facts| name == 'member.created' && facts['actor_id'] == participant.id }
    expect(recorded.map { |_, facts| facts['team_player'] }).to eq([false, false, true])
    expect(recorded.map { |_, facts| facts['active_memberships'] }).to eq([1, 2, 3])
    memberships.first.destroy!
    recorded.each { |name, facts| PervokaAchievement::DomainEventJob.perform_now(name, facts) }
    PervokaAchievement::DomainEventJob.perform_now(*recorded.last)
    expect(participant.achievements.where(type: 'TeamPlayerAchievement').count).to eq(1)
    expect(actor.awarded?(TeamPlayerAchievement)).to be(false)
  ensure
    User.current = nil
  end

  it 'does not publish a rolled back membership' do
    project = Project.where.not(id: user.memberships.select(:project_id)).first
    expect(project).not_to be_nil
    Member.transaction(requires_new: true) do
      Member.create!(user: user, project: project, role_ids: [Role.first.id])
      raise ActiveRecord::Rollback
    end
    expect(events).to be_empty
  end
end
