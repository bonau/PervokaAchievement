# New v2.0 data and a queue that v1.6.0 has to take over.
state = JSON.parse(ENV.fetch('PERVOKA_STATE'))
api = PervokaAchievement::Api
job = PervokaAchievement::DomainEventJob
mail_job = Mailer.delivery_job
ActiveJob::Base.queue_adapter = :inline
queue = ActiveJob::QueueAdapters::TestAdapter.new
mail_job.queue_adapter = ActiveJob::QueueAdapters::TestAdapter.new
person = User.create!(login: 'rollback_ci', firstname: 'Synthetic', lastname: 'CI', mail: 'rollback-ci@example.invalid')
sample = -> { api.emit('aaa_adoption_sample.sample.done', user: person, subject_id: 1, facts: { 'amount' => 1 }) || abort('Refused') }
comment = lambda do
  Journal.transaction do
    PervokaAchievement::DomainEvents.capture(person, 'journal.created', person.id, { 'notes_present' => true, 'notes_length' => 9 })
  end
end

sample.call
comment.call
rule = CustomAchievementRule.find(state.fetch('rule_id'))
types = person.achievements.pluck(:type)
abort "v2.0 awards missing: #{types}" unless types.sort == %w[AdoptionSampleAchievement FirstCommentAchievement]
abort 'v2.0 progress missing' unless AchievementProgress.find_by!(user_id: person.id, achievement_type: 'aaa_adoption_sample:counted').current_count == 1
abort 'v2.0 receipt missing' unless rule.custom_achievement_receipts.where(user_id: person.id).count == 1

mail_job.queue_adapter = queue
award = person.achievements.find_by!(type: 'FirstCommentAchievement')
Mailer.achievement_unlocked(person, award.id).deliver_later
job.queue_adapter = queue
sample.call
comment.call
Issue.transaction do
  PervokaAchievement::DomainEvents.capture(person, 'issue.created', person.id,
    { 'first_issue' => true, 'bug' => false, 'multi_tracker' => false, 'tracker_id' => 1, 'tracker_name' => 'Feature',
      'tracker_name_normalized' => 'feature', 'project_id' => 1, 'author_id' => person.id, 'priority_position' => 1,
      'distinct_trackers_by_author' => 1 })
end
queued = queue.enqueued_jobs.map { |entry| entry.select { |key, _| key.is_a?(String) } }
abort "Queue: #{queued.size}" unless queued.size == 4 && queued.to_json.scan('"schema_version":5').size == 3
puts "UPGRADE_STATE:#{state.merge(person_id: person.id, queued: queued, snapshot: pervoka_snapshot).to_json}"
