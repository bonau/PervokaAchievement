require 'pathname'
require 'find'

module PervokaAchievement
  # Advisory static inventory. Never loads or evaluates source, walks symlinks,
  # or prints source text (which can contain secrets). Dynamic calls may escape
  # detection; a finding is a migration lead, not proof of runtime use.
  module LegacyInventory
    EXTENSIONS = %w[.rb .rake .erb .haml .slim .jbuilder .builder .gemspec].freeze
    BASENAMES = %w[Rakefile Gemfile].freeze
    MAX_BYTES = 1_048_576
    SKIP_DIRS = %w[.git node_modules vendor tmp log].freeze
    TERMS = /(?<![A-Za-z0-9_])(?:register_achievement|increment_progress(?:_for)?|check_conditions_for(?:_actor)?|check_achievement|registered_keys|registered\?|registered_achievements|awarded\?|award|achievement_class|external_achievements)(?![A-Za-z0-9_])/

    def self.scan(root)
      root = Pathname.new(root).realpath
      types = Regexp.union(BuiltinRules::BY_TYPE.keys)
      pattern = /(?:#{TERMS.source}|\b(?:#{types.source})\b|<\s*(?:::)?Achievement\b|\bClass\s*\.\s*new(?:\s*\(\s*|\s+)(?:::)?Achievement\b\s*\)?)/
      findings = []
      skipped = []
      root.find do |entry|
        relative = entry.relative_path_from(root).to_s
        if entry.symlink? || (entry.directory? && SKIP_DIRS.include?(entry.basename.to_s))
          skipped << relative
          Find.prune if entry.directory?
          next
        end
        next unless entry.file? && (EXTENSIONS.include?(entry.extname) || BASENAMES.include?(entry.basename.to_s))
        if entry.size > MAX_BYTES
          skipped << relative
          next
        end

        # Whole bounded files find multiline declarations too. Only matched
        # API tokens, not surrounding source text, are returned. Incremental
        # line counting avoids rescanning the entire file for each finding.
        source = entry.open('rb') { |file| file.read(MAX_BYTES + 1) || ''.b }
        if source.bytesize > MAX_BYTES
          skipped << relative
          next
        end
        source = source.force_encoding(Encoding::UTF_8).scrub
        line = 1
        last = 0
        source.scan(pattern) do
          match = Regexp.last_match
          line += source[last...match.begin(0)].count("\n")
          last = match.begin(0)
          findings << [relative, line, match[0].gsub(/\s+/, ' ').strip]
        end
      rescue SystemCallError, EncodingError
        skipped << relative
      end
      { findings: findings.uniq.sort, skipped: skipped.uniq.sort }
    end
  end
end
