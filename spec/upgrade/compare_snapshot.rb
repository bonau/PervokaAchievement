abort 'Not v2.0.1' unless Redmine::Plugin.find(:pervoka_achievement).version.to_s == '2.0.1'
pervoka_compare(JSON.parse(ENV.fetch('PERVOKA_STATE')).fetch('snapshot'), 'v1.6.0 data in v2.0 again')
