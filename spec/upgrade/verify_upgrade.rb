abort 'Not v2.0.2' unless Redmine::Plugin.find(:pervoka_achievement).version.to_s == '2.0.2'
state = JSON.parse(ENV.fetch('PERVOKA_STATE'))
ActiveJob::Base.queue_adapter = :inline
actor = User.find_by!(login: 'admin')
api = PervokaAchievement::Api
job = PervokaAchievement::DomainEventJob

award = Achievement.find(state.fetch('award_id'))
abort 'Historical identity lost' unless award.instance_of?(Achievement) && award.user_id == actor.id &&
                                        award.definition.equal?(PervokaAchievement::BuiltinRules.for_type('ResolveFirstIssueAchievement'))
abort 'Historical dates changed' unless award.created_at.iso8601(6) == state.fetch('created_at') &&
                                        award.notified_at.iso8601(6) == state.fetch('notified_at')
abort 'Historical metadata changed' unless Achievement.text_for(award, :title) == 'Upgrade retained' && award.definition.effective_points == 43
abort 'Score changed' unless actor.achievement_score == state.fetch('score')
abort 'Awards without a definition' unless Achievement.undefined_types == { nil => 1, 'Achievement' => 1, 'RetiredAchievement' => 1 }

external = Achievement.find(state.fetch('external_id'))
abort 'External award not adopted' unless external.type == 'AdoptionSampleAchievement' && external.achievement_key == 'aaa_adoption_sample:first' &&
                                          external.created_at.iso8601(6) == state.fetch('external_created_at') && external.definition.effective_points == 31
api.emit('aaa_adoption_sample.sample.done', user: actor, subject_id: 1, facts: { 'amount' => 1 })
abort 'External award repeated' unless actor.achievements.where(type: 'AdoptionSampleAchievement').count == 1

marker = FirstAchievementOccurrence.find(state.fetch('marker_id'))
abort 'Historical first marker lost' unless marker.token == state.fetch('marker_token') && marker.claimed_event_id.nil? && marker.earliest_nonfirst_at.nil?
abort 'Historical marker reawarded' unless FirstAchievementOccurrence.resolve(actor.id, 'issue.created', SecureRandom.uuid, Time.current, true) == false
abort 'Mail by ID broken' unless Mailer.achievement_unlocked(actor, award.id).subject.include?('Upgrade retained')

pending = Achievement.find(state.fetch('pending_id'))
abort 'Pending notice changed' unless pending.notified_at.nil? && pending.notification_claim_token.nil?
claims = PervokaAchievement::NotificationClaims.claim(actor)
claimed = claims.fetch(:notifications).map { |entry| entry.fetch(:id) }
abort 'Old delivered award claimed' if claimed.include?(award.id)
abort 'Pending award omitted' unless claimed.include?(pending.id)
abort 'Premature delivery' unless pending.reload.notified_at.nil?
PervokaAchievement::NotificationClaims.acknowledge(actor, claims.fetch(:token))
abort 'Acknowledgment failed' unless pending.reload.notified_at.present?

abort 'Historical progress lost' unless AchievementProgress.find(state.fetch('progress_id')).current_count == 4
rule = CustomAchievementRule.find(state.fetch('rule_id'))
original = state.fetch('packet')
abort 'Receipt lost' unless rule.custom_achievement_receipts.pluck(:id) == [state.fetch('receipt_id')]
# The v1.1 packet format, a redelivery of the previous release and a new packet.
job.perform_now('issue.closed', { 'actor_id' => actor.id, 'speed_runner' => false, 'early_bird' => false, 'long_haul' => false, 'priority_expert' => false })
job.perform_now('journal.created', original)
abort 'Retry counted twice' unless rule.custom_achievement_receipts.count == 1
job.perform_now('journal.created', original.merge('schema_version' => 5, 'event_id' => SecureRandom.uuid, 'occurred_at' => Time.current.iso8601(6)))
abort 'Mixed-version custom award missing' unless rule.achievements.count == 1 && rule.custom_achievement_receipts.count == 2
abort 'Duplicate built-in award' unless actor.achievements.where(type: 'ResolveFirstIssueAchievement').pluck(:id) == [award.id] &&
                                        actor.achievements.where(type: 'FirstCommentAchievement').count == 1
puts "v#{ENV.fetch('PERVOKA_FROM')} production image data, external award, delivery state and mixed-version queue preserved by v2.0"
