module PervokaAchievement
  # One notification for ActiveSupport::Notifications subscribers. As a
  # transaction participant, like CommittedEvent, it waits for the end of the
  # outermost transaction on Redmine's main connection.
  class Diagnostic
    def initialize(name, payload)
      @name = name
      @payload = payload
    end

    def deliver_after_transaction
      connection = ActiveRecord::Base.connection
      if connection.current_transaction.joinable?
        connection.add_transaction_record(self)
      else
        deliver
      end
    rescue StandardError => error
      log_failure(error)
    end

    def trigger_transactional_callbacks?
      true
    end

    def before_committed!; end

    def committed!(**_options)
      deliver
    end

    # After the rollback of a savepoint, the transaction around it is still open.
    def rolledback!(**_options)
      deliver_after_transaction
    end

    private

    # A failing subscriber cannot fail the completed request or job.
    def deliver
      ActiveSupport::Notifications.instrument(@name, @payload)
    rescue StandardError => error
      log_failure(error)
    end

    def log_failure(error)
      Rails.logger.error("PervokaAchievement #{@name} diagnostic delivery failed (#{error.class})")
    end
  end
end
