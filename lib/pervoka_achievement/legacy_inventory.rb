require 'pathname'
require 'find'

module PervokaAchievement
  # Advisory static inventory. Never loads or evaluates source, walks symlinks,
  # or prints source text (which can contain secrets). Dynamic calls may escape
  # detection; a finding is a migration lead, not proof of runtime use.
  module LegacyInventory
    EXTENSIONS = %w[.rb .rake .erb .haml .slim].freeze
    MAX_BYTES = 1_048_576
    SKIP_DIRS = %w[.git node_modules vendor tmp log].freeze
    TERMS = /(?<![A-Za-z0-9_])(?:register_achievement|increment_progress(?:_for)?|check_conditions_for(?:_actor)?|check_achievement|registered_keys|registered\?|awarded\?|award|achievement_class|external_achievements)(?![A-Za-z0-9_])/
    def self.scan(root)
      root = Pathname.new(root).realpath
      types = Regexp.union(BuiltinRules::BY_TYPE.keys)
      pattern = /(?:#{TERMS.source}|\b(?:#{types.source})\b|<\s*(?:::)?Achievement\b)/
      findings = []
      skipped = []
      root.find do |entry|
        if entry.symlink? || (entry.directory? && SKIP_DIRS.include?(entry.basename.to_s))
          Find.prune if entry.directory?
          next
        end
        next unless entry.file? && EXTENSIONS.include?(entry.extname)
        relative = entry.relative_path_from(root).to_s
        if entry.size > MAX_BYTES
          skipped << relative
          next
        end
        entry.open('r:bom|utf-8') do |file|
          file.each_line.with_index(1) do |line, number|
            line.scrub.scan(pattern).uniq.each { |match| findings << [relative, number, match.strip] }
          end
        end
      rescue SystemCallError, EncodingError
        skipped << entry.relative_path_from(root).to_s
      end
      { findings: findings.sort, skipped: skipped.uniq.sort }
    end
  end
end
