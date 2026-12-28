require 'json'

module PervokaAchievement
  # Closed JSON AST: each node has exactly one supported shape; no
  # constant lookup, reflection, eval, queries or arbitrary callbacks.
  class RuleExpression
    class Invalid < StandardError; end
    MAX_BYTES = 16_384
    MAX_NODES = 64
    MAX_DEPTH = 6
    MAX_CHILDREN = 16
    MAX_SECONDS = 0.025

    attr_reader :tree

    def initialize(event, source)
      raise Invalid unless RuleCatalog::EVENTS.key?(event)
      raise Invalid unless source.is_a?(String) && source.bytesize <= MAX_BYTES

      @tree = JSON.parse(source, max_nesting: 20)
      @event = event
      @references = {}
      @count = 0
      @deadline = monotonic + MAX_SECONDS
      validate(@tree, 1)
    rescue JSON::ParserError, JSON::NestingError
      raise Invalid
    end

    def matches?(facts)
      @deadline = monotonic + MAX_SECONDS
      # Validate EVERY referenced fact before boolean evaluation. Missing
      # or corrupt facts must never turn into awards through NOT or OR.
      return false unless facts.is_a?(Hash)
      return false unless @references.all? { |key, type| facts.key?(key) && RuleCatalog.type_valid?(facts[key], type) }

      evaluate(@tree, facts)
    rescue Invalid
      false
    end

    private

    def monotonic
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def budget!
      raise Invalid if monotonic > @deadline
    end

    def validate(node, depth)
      budget!
      @count += 1
      raise Invalid if @count > MAX_NODES || depth > MAX_DEPTH || !node.is_a?(Hash)

      case node.keys.sort
      when ['all'], ['any']
        children = node.values.first
        raise Invalid unless children.is_a?(Array) && children.length.between?(1, MAX_CHILDREN)
        children.each { |child| validate(child, depth + 1) }
      when ['not']
        validate(node['not'], depth + 1)
      when ['always']
        raise Invalid unless node['always'] == true
      when %w[field op value], %w[aggregate op value]
        validate_comparison(node)
      else
        raise Invalid
      end
    end

    def validate_comparison(node)
      key = node['field'] || node['aggregate']
      catalog = node.key?('field') ? RuleCatalog::EVENTS.fetch(@event) : RuleCatalog::AGGREGATES.fetch(@event, {})
      type = catalog[key]
      raise Invalid unless type && RuleCatalog::OPERATORS.fetch(type).include?(node['op'])
      raise Invalid unless RuleCatalog.type_valid?(node['value'], type)

      @references[key] = type
    end

    def evaluate(node, facts)
      budget!
      return node['all'].all? { |child| evaluate(child, facts) } if node.key?('all')
      return node['any'].any? { |child| evaluate(child, facts) } if node.key?('any')
      return !evaluate(node['not'], facts) if node.key?('not')
      return true if node.key?('always')

      left = facts.fetch(node['field'] || node['aggregate'])
      right = node['value']
      case node['op']
      when 'eq' then left == right
      when 'ne' then left != right
      when 'lt' then left < right
      when 'lte' then left <= right
      when 'gt' then left > right
      when 'gte' then left >= right
      else false
      end
    end
  end
end
