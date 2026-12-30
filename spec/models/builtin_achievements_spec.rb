require File.expand_path('../../spec_helper', __FILE__)
require 'active_support/testing/time_helpers'

# Replaces the 21 class specs of 1.x. Identities and metadata are written out
# here once more on purpose: they are what stored awards, settings, REST
# clients and translations rely on.
RSpec.describe 'Built-in achievements', type: :model do
  include ActiveSupport::Testing::TimeHelpers

  # type => [category, tier, points, tags], in the order of pages and REST
  METADATA = {
    'AttachAPictureAchievement' => [:social, :bronze, 10, [:exploratory]],
    'BugHunterAchievement' => [:issue, :silver, 15, [:exploratory]],
    'CloseProjectAchievement' => [:project, :silver, 15, [:teamwork]],
    'CreateFirstIssueAchievement' => [:issue, :bronze, 10, [:milestone]],
    'DetailedReporterAchievement' => [:social, :bronze, 15, [:skill, :exploratory]],
    'EarlyBirdAchievement' => [:issue, :bronze, 15, [:skill]],
    'FirstCommentAchievement' => [:social, :bronze, 10, [:milestone, :teamwork]],
    'FirstLoveAchievement' => [:issue, :bronze, 10, [:milestone]],
    'ItMustBeKiddingAchievement' => [:project, :gold, 20, [:fun]],
    'LongHaulAchievement' => [:issue, :bronze, 20, [:skill, :milestone]],
    'MultiTrackerAchievement' => [:issue, :bronze, 20, [:exploratory, :skill]],
    'NightOwlAchievement' => [:issue, :bronze, 15, [:fun]],
    'PaperworkAchievement' => [:general, :bronze, 10, [:exploratory]],
    'PriorityExpertAchievement' => [:issue, :bronze, 15, [:skill]],
    'ResolveFirstIssueAchievement' => [:issue, :silver, 15, [:milestone, :skill]],
    'SelfAssignedAchievement' => [:issue, :bronze, 10, [:fun]],
    'SpeedRunnerAchievement' => [:issue, :gold, 25, [:fun, :skill]],
    'TeamPlayerAchievement' => [:social, :gold, 20, [:teamwork]],
    'TimeTrackerAchievement' => [:issue, :bronze, 10, [:milestone]],
    'WeekendWarriorAchievement' => [:issue, :bronze, 15, [:fun]],
    'WikiEditorAchievement' => [:wiki, :bronze, 10, [:milestone, :exploratory]]
  }.freeze

  describe 'definitions' do
    let(:definitions) { PervokaAchievement::BuiltinRules.definitions }

    it 'keep their order, identity and metadata' do
      expect(Achievement.available_definitions.first(21)).to eq(definitions)
      actual = definitions.map { |d| [d.name, [d.category, d.tier, d.points, d.tags]] }
      expect(actual).to eq(METADATA.to_a)
      expect(definitions.map(&:target_count)).to all(be_nil)
      expect(definitions.flat_map(&:tags) - Achievement::TAGS).to be_empty
      expect(definitions.map(&:tier) - Achievement::TIERS).to be_empty
      expect(definitions.map(&:category) - Achievement::CATEGORIES).to be_empty
    end

    it 'use the type as every public name, and the former names of files and translations' do
      definition = Achievement.definition_for_type('AttachAPictureAchievement')
      expect([definition.name, definition.to_s, definition.key]).to all(eq('AttachAPictureAchievement'))
      expect(definition.parameter_name).to eq('attach_a_picture_achievement')
      expect(definition.icon_name).to eq('attach_a_picture')
      expect(definition.locale_prefix).to eq('achievement.attach_a_picture_achievement')
      expect(definition.locale_prefix(:title)).to eq('achievement.attach_a_picture_achievement.title')
      expect(definition.external?).to be(false)
      expect(Achievement.definition_for_type('attachapictureachievement')).to be_nil
    end

    it 'are frozen in depth' do
      definitions.each do |definition|
        values = definition.instance_variables.map { |name| definition.instance_variable_get(name) }
        expect([definition, *values, *definition.tags]).to all(be_frozen)
      end
    end

    it 'have an icon, and a translation in every language' do
      root = File.expand_path('../..', __dir__)
      icons = Dir[File.join(root, 'assets/images/achievements/*.svg')].map { |file| File.basename(file, '.svg') }
      expect(definitions.map(&:icon_name) - icons).to be_empty
      %w[en ja zh-CN zh-TW].each do |language|
        texts = YAML.load_file(File.join(root, "config/locales/#{language}.yml")).fetch(language).fetch('achievement')
        missing = definitions.reject { |d| %w[title description quote].all? { |field| texts.dig(d.parameter_name, field).present? } }
        expect(missing.map(&:name)).to be_empty, language
      end
    end
  end

  # From a real save, through the committed event and the job, to the award.
  describe 'awards' do
    fixtures :users, :email_addresses, :projects, :issues, :trackers, :issue_statuses, :enumerations, :projects_trackers,
             :roles, :members, :member_roles, :enabled_modules, :attachments, :journals, :time_entries,
             :wikis, :wiki_pages, :wiki_contents

    let(:user) { User.find(2) }
    let(:other) { User.find(1) }
    let(:project) { Project.find(1) }
    let(:open_status) { IssueStatus.where(is_closed: false).first }
    let(:closed_status) { IssueStatus.where(is_closed: true).first }
    let(:captured) { [] }

    before do
      User.current = user
      allow(Mailer).to receive(:achievement_unlocked).and_return(double(deliver_later: nil))
      allow(PervokaAchievement::DomainEventJob).to receive(:perform_later) { |name, facts| captured << [name, facts] }
    end
    after { User.current = nil }

    # Every event is delivered twice: no award may ever be made twice.
    def types_after(account = user)
      captured.clear
      yield
      captured.each { |name, facts| 2.times { PervokaAchievement::DomainEventJob.perform_now(name, facts) } }
      types = account.achievements.reload.pluck(:type)
      expect(types).to eq(types.uniq)
      types
    end

    def create_issue(**attributes)
      issue = Issue.create!({ project_id: 1, tracker_id: 1, subject: 'Synthetic', author_id: user.id, status: open_status,
                      priority: IssuePriority.first }.merge(attributes))
      Issue.find(issue.id) # The nested set has changed the lock version.
    end

    # The creation itself awards too, so its events are not delivered.
    def types_after_closing(age: 1.hour, **attributes)
      issue = create_issue(**attributes)
      issue.update_columns(created_on: Time.current - age)
      types = types_after { Issue.find(issue.id).update!(status: closed_status) }
      hours = captured.filter_map { |name, facts| facts['hours_since_created'] if name == 'issue.closed' }
      expect(hours).to match([be_within(0.1).of(age / 1.hour)])
      types
    end

    it 'comments: any note, and 200 characters or more' do
      comment = ->(notes) { types_after { Journal.create!(journalized: Issue.find(1), user: user, notes: notes) } }
      expect(comment.call('')).to be_empty
      expect(comment.call(nil)).to be_empty
      expect(comment.call('a' * 199)).to eq(%w[FirstCommentAchievement])
      expect(comment.call('a' * 200)).to match_array(%w[FirstCommentAchievement DetailedReporterAchievement])
      expect(comment.call('a' * 200).size).to eq(2)
    end

    it 'attachments: an image in a project, or a document' do
      save = ->(name) { types_after { Attachment.find(8).update!(filename: name, author: user) } }
      expect(save.call('sample.png')).to eq(%w[AttachAPictureAchievement])
      user.achievements.destroy_all
      expect(save.call('sample.pdf')).to eq(%w[PaperworkAchievement])
      expect(save.call('again.pdf')).to eq(%w[PaperworkAchievement])
    end

    it 'projects: closing and reopening, each for who did it' do
      expect(types_after { project.close }).to eq(%w[CloseProjectAchievement])
      User.current = other
      expect(types_after(other) { project.reopen }).to eq(%w[ItMustBeKiddingAchievement])
      expect(user.achievements.reload.pluck(:type)).to eq(%w[CloseProjectAchievement])
    end

    it 'new issues: the author, not the person who saves' do
      Issue.where(author_id: [user.id, other.id]).destroy_all
      types_after { create_issue(author_id: other.id) }
      expect(other.awarded?('CreateFirstIssueAchievement')).to be(true)
      expect(user.awarded?('CreateFirstIssueAchievement')).to be(false)
      expect(types_after { create_issue }).to include('CreateFirstIssueAchievement')
    end

    it 'new issues: a bug, and three different trackers' do
      Issue.where(author_id: user.id).destroy_all
      bug, *others = Tracker.order(:id).first(3)
      expect(bug.name).to eq('Bug')
      expect(types_after { create_issue(tracker_id: others.first.id) }).not_to include('BugHunterAchievement')
      expect(types_after { create_issue(tracker_id: bug.id) }).to include('BugHunterAchievement')
      expect(user.awarded?('MultiTrackerAchievement')).to be(false)
      expect(types_after { create_issue(tracker_id: others.last.id) }).to include('MultiTrackerAchievement')
    end

    it 'assignments: the assignee, a self-assignment, and never a group' do
      expect(types_after { create_issue }).not_to include('FirstLoveAchievement', 'SelfAssignedAchievement')
      types_after { create_issue(assigned_to_id: 3) }
      expect(User.find(3).achievements.pluck(:type)).to eq(%w[FirstLoveAchievement])
      expect(user.awarded?('SelfAssignedAchievement')).to be(false)
      issue = create_issue
      issue.assigned_to = Group.create!(lastname: 'Synthetic group')
      expect(types_after { issue.save!(validate: false) }).not_to include('FirstLoveAchievement')
      expect(captured.map(&:first)).not_to include('issue.assigned')
      expect(types_after { create_issue(assigned_to_id: user.id) }).to include('FirstLoveAchievement', 'SelfAssignedAchievement')
    end

    it 'closed issues: the person who closes, within 24 hours or after 30 days' do
      expect(types_after { create_issue }).not_to include('ResolveFirstIssueAchievement', 'SpeedRunnerAchievement')
      expect(types_after_closing(author_id: other.id, age: 2.days)).to include('ResolveFirstIssueAchievement')
      expect(other.awarded?('ResolveFirstIssueAchievement')).to be(false)
      expect(user.achievements.pluck(:type)).not_to include('SpeedRunnerAchievement', 'LongHaulAchievement')
      expect(types_after_closing(age: 23.hours)).to include('SpeedRunnerAchievement')
      expect(user.awarded?('LongHaulAchievement')).to be(false)
      expect(types_after_closing(age: 31.days)).to include('LongHaulAchievement')
    end

    it 'closed issues: before the due date' do
      expect(types_after { create_issue(due_date: 5.days.from_now) }).not_to include('EarlyBirdAchievement')
      expect(types_after_closing).not_to include('EarlyBirdAchievement')
      expect(types_after_closing(due_date: 5.days.from_now)).to include('EarlyBirdAchievement')
    end

    it 'closed issues: a priority above the default' do
      lowest, default, *, highest = IssuePriority.active.order(:position).to_a
      default.update!(is_default: true)
      expect(types_after_closing(priority: lowest)).not_to include('PriorityExpertAchievement')
      expect(types_after_closing(priority: default)).not_to include('PriorityExpertAchievement')
      expect(types_after_closing(priority: highest)).to include('PriorityExpertAchievement')
    end

    it 'saved issues: at night and at the weekend' do
      issue = create_issue
      edit = ->(*time) { types_after { travel_to(Time.zone.local(*time)) { issue.update!(subject: time.join('-')) } } }
      expect(edit.call(2026, 4, 6, 14)).to be_empty # Monday afternoon
      expect(edit.call(2026, 4, 6, 23, 30)).to eq(%w[NightOwlAchievement])
      expect(edit.call(2026, 4, 4, 12)).to match_array(%w[NightOwlAchievement WeekendWarriorAchievement]) # Saturday
      user.achievements.destroy_all
      expect(edit.call(2026, 4, 5, 12)).to eq(%w[WeekendWarriorAchievement]) # Sunday
    end

    it 'memberships: three active projects, and never a group' do
      participant = User.create!(login: 'builtin-member', firstname: 'Test', lastname: 'Participant',
                                 mail: 'builtin-member@example.test', status: User::STATUS_ACTIVE)
      projects = Project.where(status: Project::STATUS_ACTIVE).order(:id).first(3)
      role = Role.where(builtin: 0).first
      join = ->(principal, target) { Member.create!(principal: principal, project: target, roles: [role]) }
      expect(types_after(participant) { projects.first(2).each { |target| join.call(participant, target) } }).to be_empty
      expect(types_after(participant) { join.call(participant, projects.last) }).to eq(%w[TeamPlayerAchievement])
      captured.clear
      join.call(Group.create!(lastname: 'Synthetic group'), projects.first)
      expect(captured).to be_empty
    end

    it 'time entries: the user who spent the time' do
      entry = TimeEntry.find(1).dup
      entry.assign_attributes(user: user, author: other, spent_on: Date.current - 1.day, hours: 1)
      expect(types_after { entry.save! }).to eq(%w[TimeTrackerAchievement])
      expect(other.achievements).to be_empty
    end

    it 'wiki: every author of a page' do
      expect(types_after { WikiContent.find(1).update!(author: user, text: 'Synthetic') }).to eq(%w[WikiEditorAchievement])
    end
  end
end
