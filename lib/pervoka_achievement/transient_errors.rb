module PervokaAchievement
  module TransientErrors
    CLASSES = %i[Deadlocked LockWaitTimeout SerializationFailure ConnectionFailed ConnectionNotEstablished].filter_map do |name|
      ActiveRecord.const_get(name) if ActiveRecord.const_defined?(name, false)
    end.freeze
  end
end
