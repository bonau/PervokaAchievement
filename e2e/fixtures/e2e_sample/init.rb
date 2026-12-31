# Browser acceptance fixture: an external plugin with one active achievement
# definition and one that no migration has activated yet.
Redmine::Plugin.register :e2e_sample do
  name 'Acceptance sample plugin'
  version '0.0.1'
end

api = PervokaAchievement::Api
event = api.define_event 'e2e_sample.review.completed', fields: { 'lines' => 'number' }
always = { 'always' => true }
api.define_achievement 'e2e_sample:careful_reviewer', event: event, condition: always, target_count: 10,
                                                      category: :social, tier: :silver, points: 25, tags: [:teamwork]
# Replaces a 1.x type that no migration has adopted.
api.define_achievement 'e2e_sample:former_reviewer', event: event, condition: always,
                                                     replaces: 'E2eFormerReviewerAchievement'
