module PervokaAchievement
  # A distinct transaction participant for every captured save, not for every
  # model instance. Rails 6.1 and 7.2 both promote transaction records from
  # committed savepoints to their parent and discard rolled-back savepoints.
  # This avoids losing facts from multiple saves or different actors sharing
  # one outer transaction. No persistent event table is required.
  class CommittedEvent
    def initialize(name, facts)
      @name = name
      @facts = facts.freeze
    end

    def trigger_transactional_callbacks?
      true
    end

    def before_committed!; end

    def committed!(should_run_callbacks: true)
      return unless should_run_callbacks
      return if publish || RuleCatalog::EVENTS.key?(@name)

      PluginEvents.report('event_failed', @name, 'enqueue_failed')
    end

    # Returns whether the job was accepted by the queue. Never raises.
    def publish
      request_actor = User.current
      job = DomainEventJob.perform_later(@name, @facts)
      Rails.logger.error("PervokaAchievement #{@name} enqueue unsuccessful") unless job
      job ? true : false
    rescue StandardError, NotImplementedError => error
      # Inline adapters cannot schedule a delayed retry. Contain that adapter
      # error here too: it must not escape to an already-committed request.
      # Never disclose payload data or fail the already-committed operation.
      Rails.logger.error("PervokaAchievement #{@name} enqueue failed (#{error.class})")
      false
    ensure
      # An inline adapter can run Redmine mail callbacks on this thread.
      User.current = request_actor if request_actor && User.current != request_actor
    end

    def rolledback!(**_options); end
  end
end
