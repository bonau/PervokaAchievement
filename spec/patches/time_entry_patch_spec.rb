require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe PervokaAchievement::Patches::TimeEntryPatch, type: :model do
  fixtures :users, :projects, :issues, :trackers, :issue_statuses, :enumerations,
           :roles, :members, :member_roles, :enabled_modules, :time_entries

  let(:user) { User.find(2) }
  let(:entry) do
    TimeEntry.find(1).dup.tap do |record|
      record.spent_on = Date.current - 1.day
      record.hours = 1
      record.comments = 'Synthetic time entry'
    end
  end

  it 'is prepended to TimeEntry' do
    expect(TimeEntry < described_class).to be_truthy
  end

  it 'retains the legacy direct check' do
    expect(TimeTrackerAchievement).to receive(:check_conditions_for).with(entry)
    entry.check_achievement
  end

  it 'publishes a minimal committed create event for the time owner' do
    allow(PervokaAchievement::DomainEventJob).to receive(:perform_later)
    entry.author = User.find(1)
    entry.save!
    expect(entry.author_id).not_to eq(user.id)
    expect(PervokaAchievement::DomainEventJob).to have_received(:perform_later).once
      .with('time_entry.created', {
        'actor_id' => user.id, 'subject_id' => entry.id, 'occurred_at' => kind_of(String),
        'schema_version' => PervokaAchievement::RuleCatalog::SCHEMA_VERSION, 'event_id' => kind_of(String), 'hours' => 1.0, 'project_id' => entry.project_id
      })

    entry.update!(comments: 'Updated entry')
    expect(PervokaAchievement::DomainEventJob).to have_received(:perform_later).once
  end

  it 'does not enqueue a rolled-back creation' do
    expect(PervokaAchievement::DomainEventJob).not_to receive(:perform_later)
    TimeEntry.transaction(requires_new: true) do
      entry.save!
      raise ActiveRecord::Rollback
    end
  end

  it 'does not reject a saved time entry when enqueue raises' do
    allow(PervokaAchievement::DomainEventJob).to receive(:perform_later).and_raise('queue unavailable')
    expect(entry.save!).to be(true)
    expect(entry.reload.comments).to eq('Synthetic time entry')
  end
end
