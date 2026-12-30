require File.expand_path('../../spec_helper', __FILE__)
require 'active_support/testing/time_helpers'

RSpec.describe PervokaAchievement::Patches::IssuePatch, type: :model do
  include ActiveSupport::Testing::TimeHelpers
  fixtures :users, :projects, :issues, :trackers, :issue_statuses,
           :projects_trackers, :enumerations, :issue_categories,
           :roles, :members, :member_roles, :enabled_modules

  let(:issue) { Issue.find(1) }
  let(:user) { User.find(2) }
  let(:other) { User.find(1) }
  let(:events) { [] }
  before do
    User.current = user
    allow(PervokaAchievement::DomainEventJob).to receive(:perform_later) { |name, facts| events << [name, facts] }
  end
  after { User.current = nil }

  it 'retains explicit synchronous checks' do
    allow(issue).to receive(:saved_change_to_assigned_to_id?).and_return(true)
    allow(issue).to receive(:assigned_to).and_return(user)
    expect(FirstLoveAchievement).to receive(:check_conditions_for).with(user)
    issue.check_achievement
  end

  it 'captures creation and assignment for the distinct recipient, and no content' do
    # Retained fixture history must not be reported as first.
    Issue.where(author_id: user.id).exists? || Issue.find(1).update_columns(author_id: user.id)
    Issue.where(assigned_to_id: user.id).exists? || Issue.find(1).update_columns(assigned_to_id: user.id)
    new_issue = Issue.create!(project_id: 1, tracker_id: 1, subject: 'Synthetic secret',
                              author_id: user.id, assigned_to_id: user.id,
                              status_id: 1, priority: IssuePriority.first)
    expect(events).to include(['issue.created', hash_including('actor_id' => user.id,
      'subject_id' => new_issue.id, 'first_issue' => false, 'bug' => true, 'tracker_name_normalized' => 'bug')])
    expect(events).to include(['issue.assigned', hash_including('actor_id' => user.id, 'first_love' => false)])
    expect(events).to include(['issue.self_assigned', hash_including('actor_id' => user.id)])
    expect(events.inspect).not_to include('Synthetic secret')
  end

  it 'marks the first observable authored and assigned issue, not later issues' do
    fresh = User.create!(login: 'first-event-fixture', firstname: 'First', lastname: 'Fixture',
      mail: 'first-event-fixture@example.test', status: User::STATUS_ACTIVE)
    # Core Redmine permits an active issue author to be assigned to that issue.
    User.current = fresh
    2.times do |i|
      Issue.create!(project_id: 1, tracker_id: 1, subject: "Synthetic #{i}",
        author_id: fresh.id, assigned_to_id: fresh.id, status_id: 1, priority: IssuePriority.first)
    end
    expect(events.select { |name, _| name == 'issue.created' }.map { |_, facts| facts['first_issue'] }).to eq([true, false])
    expect(events.select { |name, _| name == 'issue.assigned' }.map { |_, facts| facts['first_love'] }).to eq([true, false])
    expect(FirstAchievementOccurrence.where(user_id: fresh.id)).to be_empty
  end

  it 'captures local calendar facts without changing the event instant' do
    user.pref.update!(time_zone: 'Taipei')
    User.current = User.find(user.id)
    travel_to(Time.utc(2026, 12, 25, 15, 30)) do
      issue.update!(subject: 'Local late-night edit')
    end
    payload = events.find { |name, _| name == 'issue.saved' }.last
    expect(payload).to include('local_hour' => 23, 'night_owl' => true, 'local_weekday' => 5)
    expect(Time.iso8601(payload['occurred_at'])).to eq(Time.utc(2026, 12, 25, 15, 30))
    events.clear
    travel_to(Time.utc(2026, 12, 25, 16, 30)) do
      issue.update!(subject: 'Local weekend edit')
    end
    expect(events.find { |name, _| name == 'issue.saved' }.last).to include('local_hour' => 0, 'weekend_warrior' => true)
  end

  it 'matches Redmine server-local calendar when the personal timezone is unset' do
    previous_tz = ENV['TZ']
    previous_default = Setting.default_users_time_zone
    ENV['TZ'] = 'Asia/Taipei'
    Setting.default_users_time_zone = ''
    user.pref.update!(time_zone: '')
    User.current = User.find(user.id)
    expect(User.current.time_zone).to be_nil
    travel_to(Time.utc(2026, 12, 25, 2, 0)) do
      issue.update!(subject: 'Local morning edit')
    end
    payload = events.find { |name, _| name == 'issue.saved' }.last
    expect(payload).to include('local_hour' => 10, 'night_owl' => false, 'local_weekday' => 5)
    expect(Time.iso8601(payload['occurred_at'])).to eq(Time.utc(2026, 12, 25, 2, 0))
    events.clear
    travel_to(Time.utc(2026, 12, 25, 16, 30)) do
      issue.update!(subject: 'Local weekend edit')
    end
    expect(events.find { |name, _| name == 'issue.saved' }.last).to include('local_hour' => 0, 'weekend_warrior' => true)
  ensure
    ENV['TZ'] = previous_tz
    Setting.default_users_time_zone = previous_default
  end

  it 'keeps other committed issue events when a read-only first candidate query fails' do
    allow(FirstAchievementOccurrence).to receive(:candidate).and_wrap_original do |method, &block|
      # An actual database error inside the observation savepoint, not just a
      # Ruby exception. The fixture never touches production tables or data.
      method.call { FirstAchievementOccurrence.connection.execute('SELECT nonexistent_first_fact_column FROM first_achievement_occurrences') }
    end
    Issue.create!(project_id: 1, tracker_id: 1, subject: 'Synthetic observation failure',
      author_id: user.id, assigned_to_id: user.id, status_id: 1, priority: IssuePriority.first)
    expect(events).to include(['issue.assigned', hash_including('first_love' => nil)])
    expect(events).to include(['issue.created', hash_including('first_issue' => nil, 'bug' => true)])
    expect(events).to include(['issue.self_assigned', hash_including('actor_id' => user.id)])
    expect(events).to include(['issue.saved', hash_including('actor_id' => user.id)])
    expect(FirstAchievementOccurrence.where(user_id: user.id)).to be_empty
  end

  it 'captures the save actor and time even for ordinary updates' do
    travel_to(Time.zone.local(2026, 12, 21, 21, 59)) do
      issue.update!(subject: 'Ordinary edit before night')
    end
    expect(events).to include(['issue.saved', hash_including('actor_id' => user.id, 'night_owl' => false, 'weekend_warrior' => false, 'local_hour' => 21, 'local_weekday' => 1)])
    events.clear
    travel_to(Time.zone.local(2026, 12, 21, 22, 0)) do
      Issue.transaction do
        issue.update!(subject: 'Night edit')
        expect(events).to be_empty
        User.current = other
        issue.update!(subject: 'Second actor edit')
        expect(events).to be_empty
      end
    end
    saved = events.select { |name, _| name == 'issue.saved' }
    expect(saved.map { |_, facts| facts['actor_id'] }).to eq([user.id, other.id])
    expect(saved.all? { |_, facts| facts['night_owl'] && !facts['weekend_warrior'] }).to be(true)
    expect(saved.map { |_, facts| facts['event_id'] }.uniq.size).to eq(2)
  end

  it 'does not publish rolled back inner or outer saves' do
    travel_to(Time.zone.local(2026, 12, 26, 23, 0)) do
      Issue.transaction(requires_new: true) do
        issue.update!(subject: 'Outer rollback')
        Issue.transaction(requires_new: true) do
          issue.update!(subject: 'Inner commit')
        end
        raise ActiveRecord::Rollback
      end
      expect(events).to be_empty
      issue.reload
      Issue.transaction do
        Issue.transaction(requires_new: true) do
          issue.update!(subject: 'Inner rollback')
          raise ActiveRecord::Rollback
        end
        issue.reload.update!(subject: 'Committed weekend')
      end
    end
    expect(events.count { |name, _| name == 'issue.saved' }).to eq(1)
    expect(events.last.last).to include('weekend_warrior' => true, 'night_owl' => true)
  end

  it 'captures close facts at the transition, not when the job runs' do
    closed = IssueStatus.where(is_closed: true).first
    open_status = IssueStatus.where(is_closed: false).first
    travel_to(Time.zone.local(2026, 12, 21, 12, 0)) do
      issue.update_columns(created_on: Time.current - 23.hours - 59.minutes,
                           status_id: open_status.id, start_date: nil, due_date: Date.current)
      issue.reload.update!(status: closed)
      issue.update!(status: open_status)
    end
    name, payload = events.find { |event, _| event == 'issue.closed' }
    expect(payload).to include('actor_id' => user.id, 'speed_runner' => true,
                               'early_bird' => true, 'long_haul' => false, 'days_until_due' => 0)
    expect(issue.reload.closed?).to be(false)
    User.current = other
    2.times { PervokaAchievement::DomainEventJob.perform_now(name, payload) }
    expect(user.achievements.where(type: 'SpeedRunnerAchievement').count).to eq(1)
    expect(other.awarded?(SpeedRunnerAchievement)).to be(false)
  end

  it 'does not reject committed saves when an inline adapter cannot schedule retries' do
    allow(PervokaAchievement::DomainEventJob).to receive(:perform_later).and_raise(NotImplementedError, 'delayed enqueue unavailable')
    expect(issue.update!(subject: 'Still saved after inline adapter error')).to be(true)
    expect(issue.reload.subject).to eq('Still saved after inline adapter error')
  end

  it 'does not reject committed saves when enqueue raises' do
    allow(PervokaAchievement::DomainEventJob).to receive(:perform_later).and_raise('queue unavailable')
    travel_to(Time.zone.local(2026, 12, 26, 12, 0)) do
      expect(issue.update!(subject: 'Still saved')).to be(true)
    end
  end
end
