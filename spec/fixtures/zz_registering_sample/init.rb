# Test fixture: a plugin that still uses the 1.x interface. Redmine must not boot with it.
Redmine::Plugin.register :zz_registering_sample do
  name 'Unmigrated registration sample'
  version '0.0.1'
end

PervokaAchievement::Api.register_achievement :old_registration, points: 25
