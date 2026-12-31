# Test fixture: an external plugin whose ID sorts, and so migrates, before
# pervoka_achievement. CI mounts it into a disposable container.
Redmine::Plugin.register :aaa_adoption_sample do
  name 'Adoption order sample'
  version '0.0.1'
end

PervokaAchievement::Api.define_event 'aaa_adoption_sample.sample.done', fields: { 'amount' => 'number' }
PervokaAchievement::Api.define_achievement 'aaa_adoption_sample:first', event: 'aaa_adoption_sample.sample.done',
                                           condition: { 'always' => true }, points: 25,
                                           replaces: 'AdoptionSampleAchievement'
PervokaAchievement::Api.define_achievement 'aaa_adoption_sample:counted', event: 'aaa_adoption_sample.sample.done',
                                           condition: { 'always' => true }, points: 5, target_count: 3
