namespace :pervoka_achievement do
  desc 'Read-only scan of installed plugins for v2.0 legacy achievement interfaces'
  task legacy_inventory: :environment do
    require_relative '../pervoka_achievement/legacy_inventory'
    Redmine::Plugin.all.sort_by { |plugin| plugin.id.to_s }.each do |plugin|
      next if plugin.id.to_s == 'pervoka_achievement'

      result = PervokaAchievement::LegacyInventory.scan(plugin.directory)
      result[:findings].each do |path, line, term|
        puts "#{plugin.id}:#{path.inspect}:#{line}: #{term}"
      end
      result[:skipped].each { |path| puts "#{plugin.id}:#{path.inspect}: not scanned" }
    rescue SystemCallError => error
      warn "#{plugin.id}: not scanned (#{error.class})"
    end
    puts 'Advisory only: review findings and dynamic integration calls; see docs/V2_MIGRATION.md.'
  end
end
