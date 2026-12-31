# Test fixture: a plugin with a 1.x achievement class. Redmine must not boot with it.
Redmine::Plugin.register :zz_subclass_sample do
  name 'Unmigrated subclass sample'
  version '0.0.1'
end
