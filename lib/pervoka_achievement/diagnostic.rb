module PervokaAchievement
  # One notification for ActiveSupport::Notifications subscribers. As a
  # transaction participant, it waits until no transaction at all is open on
  # Redmine's main connection. That is stricter than after_commit in Rails,
  # which ignores an outer transaction with joinable: false.
  class Diagnostic
    # Transactional tests replace this, because their own transaction never ends.
    def self.transaction_open?(connection)
      connection.transaction_open?
    end

    def initialize(name, payload)
      @name = name
      @payload = payload
    end

    def deliver_after_transaction
      connection = ActiveRecord::Base.connection
      if self.class.transaction_open?(connection)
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

    # Rails calls these for a savepoint too, while the transaction around it is
    # still open.
    def committed!(**_options)
      deliver_after_transaction
    end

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
