require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe PervokaAchievement::RuleExpression do
  def compile(node, event = 'issue.closed')
    described_class.new(event, node.to_json)
  end

  it 'combines typed fields and nested logical nodes without evaluating application code' do
    expr = compile('all' => [
      { 'field' => 'tracker_name', 'op' => 'eq', 'value' => 'Bug' },
      { 'any' => [
        { 'field' => 'hours_since_created', 'op' => 'lt', 'value' => 24 },
        { 'not' => { 'field' => 'early_bird', 'op' => 'eq', 'value' => true } }
      ] }
    ])
    expect(expr.matches?('tracker_name' => 'Bug', 'hours_since_created' => 23.99, 'early_bird' => true)).to be(true)
    expect(expr.matches?('tracker_name' => 'Bug', 'hours_since_created' => 24, 'early_bird' => true)).to be(false)
    expect(expr.matches?('tracker_name' => 'Bug', 'hours_since_created' => 24, 'early_bird' => false)).to be(true)
  end

  it 'fails closed for missing or invalid facts even under negation or an otherwise matching OR' do
    expect(compile('not' => { 'field' => 'hours_since_created', 'op' => 'lt', 'value' => 24 }).matches?({})).to be(false)
    expr = compile('any' => [{ 'always' => true }, { 'field' => 'hours_since_created', 'op' => 'gt', 'value' => 1 }])
    expect(expr.matches?('hours_since_created' => '25')).to be(false)
    expect(expr.matches?('hours_since_created' => nil)).to be(false)
    expect(expr.matches?('hours_since_created' => 25)).to be(true)
  end

  it 'gives the same result despite scheduler pauses while validating and evaluating a bounded tree' do
    # A clock jump made the previous wall-time budget silently reject a valid tree.
    allow(Process).to receive(:clock_gettime).and_call_original
    tick = 0
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { tick += 1 }
    expr = compile('all' => Array.new(16) { { 'always' => true } })
    expect(expr.matches?({})).to be(true)
  end

  it 'supports only named captured aggregates for the selected event' do
    node = { 'aggregate' => 'distinct_trackers_by_author', 'op' => 'gte', 'value' => 3 }
    expr = compile(node, 'issue.created')
    expect(expr.matches?('distinct_trackers_by_author' => 2)).to be(false)
    expect(expr.matches?('distinct_trackers_by_author' => 3)).to be(true)
    expect { compile(node, 'issue.closed') }.to raise_error(described_class::Invalid)
  end

  it 'rejects unknown keys, event fields, operators, types and malformed nodes' do
    invalid = [
      nil, [], {}, { 'always' => false }, { 'all' => [] }, { 'not' => nil },
      { 'field' => 'notes', 'op' => 'eq', 'value' => 'x' },
      { 'field' => 'tracker_name', 'op' => 'gt', 'value' => 'Bug' },
      { 'field' => 'hours_since_created', 'op' => 'lt', 'value' => '24' },
      { 'field' => 'hours_since_created', 'op' => 'lt', 'value' => 1, 'extra' => true },
      { 'aggregate' => 'arbitrary', 'op' => 'eq', 'value' => 3 }
    ]
    invalid.each { |node| expect { compile(node) }.to raise_error(described_class::Invalid) }
    expect { compile({ 'always' => true }, 'unknown') }.to raise_error(described_class::Invalid)
  end

  it 'rejects oversized input, deep, wide and high-node-count trees' do
    leaf = { 'always' => true }
    deep = 6.times.reduce(leaf) { |node, _| { 'not' => node } }
    wide = { 'all' => Array.new(17, leaf) }
    many = { 'all' => Array.new(8) { { 'all' => Array.new(8, leaf) } } }
    [deep, wide, many].each { |node| expect { compile(node) }.to raise_error(described_class::Invalid) }
    expect { described_class.new('issue.closed', ' ' * 16_385) }.to raise_error(described_class::Invalid)
    expect { described_class.new('issue.closed', '{') }.to raise_error(described_class::Invalid)
  end

  it 'can express every condition shape used by the 21 existing built-in achievements' do
    mapping = {
      'journal.created' => %w[notes_present notes_length],
      'attachment.saved' => %w[image_in_project paperwork_eligible],
      'time_entry.created' => [], 'wiki.updated' => [],
      'issue.assigned' => %w[first_love], 'issue.self_assigned' => [],
      'issue.created' => %w[first_issue bug multi_tracker],
      'issue.closed' => %w[speed_runner early_bird long_haul priority_expert],
      'issue.saved' => %w[night_owl weekend_warrior],
      'project.closed' => [], 'project.reopened' => [],
      'member.created' => %w[team_player]
    }
    mapping.each do |event, fields|
      expect(compile({ 'always' => true }, event).matches?({})).to be(true)
      fields.each do |field|
        value = field == 'notes_length' ? 200 : true
        operator = field == 'notes_length' ? 'gte' : 'eq'
        expect(compile({ 'field' => field, 'op' => operator, 'value' => value }, event).matches?(field => value)).to be(true)
      end
    end
  end
end
