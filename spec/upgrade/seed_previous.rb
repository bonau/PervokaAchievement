# Runs in the previous release image, with its own classes and 1.x interface.
abort 'Unexpected previous version' unless Redmine::Plugin.find(:pervoka_achievement).version.to_s == ENV.fetch('PERVOKA_FROM')
ActiveJob::Base.queue_adapter = :inline
actor = User.find_by!(login: 'admin')
v2 = ENV.fetch('PERVOKA_FROM').start_with?('2.')
if v2
  award = Achievement.create!(type: 'ResolveFirstIssueAchievement', user: actor, notified_at: Time.current)
  pending = Achievement.create!(type: 'TimeTrackerAchievement', user: actor)
else
  award = ResolveFirstIssueAchievement.create!(user: actor, notified_at: Time.current)
  pending = TimeTrackerAchievement.create!(user: actor)
end
now = Time.current
# Historical rows without a definition: no type, the base type and a removed class.
Achievement.insert_all!([nil, 'Achievement', 'RetiredAchievement'].map do |type|
  { user_id: actor.id, type: type, created_at: now, updated_at: now, notified_at: now }
end)
marker = FirstAchievementOccurrence.create!(user_id: actor.id, event_kind: 'issue.created', token: SecureRandom.uuid)
AchievementSetting.create!(achievement_type: 'ResolveFirstIssueAchievement', enabled: true, custom_title: 'Upgrade retained', custom_points: 43)
progress = AchievementProgress.create!(user: actor, achievement_type: 'ResolveFirstIssueAchievement', current_count: 4)
rule = CustomAchievementRule.create!(title: 'Queued upgrade fixture', description: 'Two committed comments', event_name: 'journal.created',
                                     condition_json: { always: true }.to_json, target_count: 2, enabled: true)
packet = { 'actor_id' => actor.id, 'subject_id' => 1, 'schema_version' => Integer(ENV.fetch('PERVOKA_SCHEMA')),
           'event_id' => SecureRandom.uuid, 'occurred_at' => Time.current.iso8601(6), 'notes_present' => true, 'notes_length' => 25 }
PervokaAchievement::DomainEventJob.perform_now('journal.created', packet)
receipt = rule.custom_achievement_receipts.sole
if v2
  PervokaAchievement::Api.emit('aaa_adoption_sample.sample.done', user: actor, subject_id: 1, facts: { 'amount' => 1 })
  external_award = actor.achievements.find_by!(type: 'AdoptionSampleAchievement')
else
  PervokaAchievement::Api.register_achievement(:adoption_sample, points: 25)
  external_award = PervokaAchievement::Api.award(:adoption_sample, actor) || actor.achievements.find_by!(type: 'AdoptionSampleAchievement')
end
AchievementSetting.create!(achievement_type: 'AdoptionSampleAchievement', enabled: true, custom_points: 31)
state = {
  external_id: external_award.id, external_created_at: external_award.reload.created_at.iso8601(6), award_id: award.id,
  pending_id: pending.id, marker_id: marker.id, marker_token: marker.token, created_at: award.reload.created_at.iso8601(6),
  notified_at: award.notified_at.iso8601(6), progress_id: progress.id, rule_id: rule.id, receipt_id: receipt.id, packet: packet,
  score: actor.achievement_score
}
puts "UPGRADE_STATE:#{state.to_json}"
