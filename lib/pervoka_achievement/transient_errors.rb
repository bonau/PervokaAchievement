module PervokaAchievement
  module TransientErrors
    CLASSES = %i[Deadlocked LockWaitTimeout SerializationFailure ConnectionFailed ConnectionNotEstablished].filter_map do |name|
      ActiveRecord.const_get(name) if ActiveRecord.const_defined?(name, false)
    end.freeze
    MYSQL_SAVEPOINT_MISSING = 1305

    # True only when the server says that exactly this savepoint is gone. One
    # that Rails still holds disappears only with its transaction.
    def self.savepoint_missing?(error, name)
      cause = error.cause
      code = cause.try(:error_number) || cause.try(:error_code)
      name.present? && code == MYSQL_SAVEPOINT_MISSING &&
        cause.message.match?(/\bSAVEPOINT #{Regexp.escape(name)} does not exist/i)
    end
  end
end
