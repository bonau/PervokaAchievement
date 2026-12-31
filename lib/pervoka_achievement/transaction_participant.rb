module PervokaAchievement
  # Runs once, after the outermost transaction on Redmine's main connection has
  # really been committed, and never if any transaction around it is rolled
  # back. A save cannot use after_commit alone: inside an outer transaction with
  # joinable: false, Rails calls it when a savepoint ends.
  class TransactionParticipant
    # The one thing that a transactional test replaces, because the transaction
    # that Rails wraps around it never ends.
    def self.transaction_open?(connection)
      connection.transaction_open?
    end

    def trigger_transactional_callbacks?
      true
    end

    def before_committed!; end

    def committed!(should_run_callbacks: true)
      return unless should_run_callbacks

      run unless wait_for_open_transaction
    end

    def rolledback!(**_options); end

    private

    # Returns whether a transaction is still open, which now holds this object.
    def wait_for_open_transaction
      connection = ActiveRecord::Base.connection
      return false unless TransactionParticipant.transaction_open?(connection)

      connection.add_transaction_record(self)
      true
    end
  end
end
