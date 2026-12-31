module PervokaAchievement
  # One notification for ActiveSupport::Notifications subscribers. It runs when
  # no transaction is open any more, whether that was committed or rolled back.
  class Diagnostic < TransactionParticipant
    def initialize(name, payload)
      super()
      @name = name
      @payload = payload
    end

    def deliver_after_transaction
      run unless wait_for_open_transaction
    rescue StandardError => error
      log_failure(error)
    end

    # Rails can call these for a savepoint, too.
    def committed!(**_options)
      deliver_after_transaction
    end

    def rolledback!(**_options)
      deliver_after_transaction
    end

    private

    # A failing subscriber cannot fail the completed request or job.
    def run
      ActiveSupport::Notifications.instrument(@name, @payload)
    rescue StandardError => error
      log_failure(error)
    end

    def log_failure(error)
      Rails.logger.error("PervokaAchievement #{@name} diagnostic delivery failed (#{error.class})")
    end
  end
end
