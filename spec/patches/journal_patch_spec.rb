require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe PervokaAchievement::Patches::JournalPatch, type: :model do
  fixtures :users, :projects, :issues, :trackers, :issue_statuses,
           :enumerations, :projects_trackers, :roles, :members,
           :member_roles, :enabled_modules, :journals

  let(:user) { User.find(2) }
  let(:issue) { Issue.find(1) }

  describe '#check_achievement' do
    it 'is defined on Journal' do
      journal = Journal.new(journalized: issue, user: user)
      expect(journal).to respond_to(:check_achievement)
    end
  end

  describe 'committed journal events' do
    it 'publishes facts without storing comment text in the job payload' do
      expect(PervokaAchievement::DomainEventJob).to receive(:perform_later)
        .with('journal.created', hash_including('actor_id' => user.id, 'notes_present' => true,
                                               'notes_length' => 12))
        .and_wrap_original do |_enqueue, _event, facts|
          expect(facts.keys).to contain_exactly('actor_id', 'subject_id', 'occurred_at', 'schema_version', 'event_id', 'notes_present', 'notes_length')
        end

      Journal.create!(journalized: issue, user: user, notes: 'Test comment')
    end

    it 'does not publish when the journal creation rolls back' do
      expect(PervokaAchievement::DomainEventJob).not_to receive(:perform_later)
      Journal.transaction(requires_new: true) do
        Journal.create!(journalized: issue, user: user, notes: 'Rolled back')
        raise ActiveRecord::Rollback
      end
    end

    it 'does not reject a committed journal when enqueue raises' do
      allow(PervokaAchievement::DomainEventJob).to receive(:perform_later).and_raise('queue unavailable')
      expect(Journal.create!(journalized: issue, user: user, notes: 'Still saved')).to be_persisted
    end
  end
end
