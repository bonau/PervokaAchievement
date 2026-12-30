abort 'Not v2.0.0' unless Redmine::Plugin.find(:pervoka_achievement).version.to_s == '2.0.0'
pervoka_compare(JSON.parse(ENV.fetch('PERVOKA_STATE')).fetch('snapshot'), 'v1.6.0 data in v2.0 again')
