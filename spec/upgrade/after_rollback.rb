# Runs in the v1.6.0 image: unchanged data, and the queue of v2.0.
abort 'Not v1.6.0' unless Redmine::Plugin.find(:pervoka_achievement).version.to_s == '1.6.0'
state = JSON.parse(ENV.fetch('PERVOKA_STATE'))
pervoka_compare(state.fetch('snapshot'), 'v2.0 data in v1.6.0')
ActiveJob::Base.queue_adapter = :inline
person = User.find(state.fetch('person_id'))
mail, *events = state.fetch('queued')
args = ActiveJob::Arguments.deserialize(mail.fetch('arguments')).last.fetch(:args)
abort 'v2.0 mail does not decode' unless Mailer.achievement_unlocked(*args).to == [person.mail]
2.times { events.each { |entry| ActiveJob::Base.execute(entry) } }
types = person.achievements.pluck(:type).compact.sort
abort "v2.0 queue: #{types}" unless types == %w[AdoptionSampleAchievement CreateFirstIssueAchievement FirstCommentAchievement]
counted = AchievementProgress.find_by!(user_id: person.id, achievement_type: 'aaa_adoption_sample:counted').current_count
abort "Progress not continued once: #{counted}" unless counted == 2
abort 'Custom rule not completed' unless person.achievements.where(custom_achievement_rule_id: state.fetch('rule_id')).count == 1
service = PervokaAchievement::NotificationClaims
delivered = []
while (batch = service.claim(person)) && batch[:notifications].any?
  delivered += batch[:notifications].map { |entry| entry[:id] }
  service.acknowledge(person, batch[:token])
end
abort 'Notices of v2.0 awards missing' unless delivered.sort == person.achievements.pluck(:id).sort
puts "UPGRADE_STATE:#{state.merge(snapshot: pervoka_snapshot).to_json}"
