module PervokaAchievement
  # The catalog is the only contract between event capture, evaluation and UI.
  # Values are scalar committed snapshots. Aggregate names are fixed calculations,
  # never user-supplied queries or method paths.
  module RuleCatalog
    SCHEMA_VERSION = 5
    SUPPORTED_SCHEMA_VERSIONS = [2, 3, 4, SCHEMA_VERSION].freeze
    COMMON_FIELDS = { 'actor_id' => 'number', 'subject_id' => 'number' }.freeze
    ISSUE = { 'tracker_id' => 'number', 'tracker_name' => 'string', 'tracker_name_normalized' => 'string',
              'project_id' => 'number', 'author_id' => 'number',
              'priority_position' => 'number' }.freeze
    EVENTS = {
      'issue.created' => ISSUE.merge('first_issue' => 'boolean', 'bug' => 'boolean', 'multi_tracker' => 'boolean'),
      'issue.closed' => ISSUE.merge('hours_since_created' => 'number', 'days_until_due' => 'number', 'speed_runner' => 'boolean',
                                    'early_bird' => 'boolean', 'long_haul' => 'boolean', 'priority_expert' => 'boolean'),
      'issue.assigned' => ISSUE.merge('first_love' => 'boolean'),
      'issue.self_assigned' => ISSUE,
      'issue.saved' => ISSUE.merge('night_owl' => 'boolean', 'weekend_warrior' => 'boolean',
                                    'local_hour' => 'number', 'local_weekday' => 'number'),
      'journal.created' => { 'notes_present' => 'boolean', 'notes_length' => 'number' },
      'attachment.saved' => { 'image_in_project' => 'boolean', 'paperwork_eligible' => 'boolean' },
      'time_entry.created' => { 'hours' => 'number', 'project_id' => 'number' },
      'wiki.updated' => {},
      'project.closed' => {},
      'project.reopened' => {},
      'member.created' => { 'team_player' => 'boolean' }
    }.transform_values { |fields| COMMON_FIELDS.merge(fields).freeze }.freeze
    AGGREGATES = {
      'issue.created' => { 'distinct_trackers_by_author' => 'number' }.freeze,
      'member.created' => { 'active_memberships' => 'number' }.freeze
    }.freeze
    OPERATORS = {
      'boolean' => %w[eq ne].freeze,
      'string' => %w[eq ne].freeze,
      'number' => %w[eq ne lt lte gt gte].freeze
    }.freeze
    MAX_ACTIVE_PER_EVENT = 100
    MAX_REPEATS = 1000

    # Administrator-owned rules and the editor stay limited to EVENTS. Only
    # code-owned definitions may read events that another plugin declared.
    def self.fields_for(event)
      EVENTS[event] || PluginDefinitions.event(event)&.then { |definition| COMMON_FIELDS.merge(definition.fields) }
    end

    def self.ui
      EVENTS.each_with_object({}) do |(event, fields), result|
        result[event] = { fields: fields, aggregates: AGGREGATES.fetch(event, {}) }
      end
    end

    def self.type_valid?(value, type)
      case type
      when 'boolean' then value == true || value == false
      when 'string' then value.is_a?(String) && value.valid_encoding? && value.bytesize <= 512
      when 'number'
        (value.is_a?(Integer) || value.is_a?(Float)) && value.finite? && value.abs <= 1_000_000_000_000
      else false
      end
    end
  end
end
