module PervokaAchievement
  # What is left of the 1.x plugin interface that v2.0 removed.
  #
  # Structural use (registering an achievement, inheriting from Achievement)
  # fails when the plugin loads. Calls that a plugin makes while a user saves
  # something never award and never raise: failing there would lose the user's
  # own change. They write one log line per interface and process, and nothing
  # else: no database access and no notification, because they can run inside
  # another record's transaction.
  module LegacyInterface
    class Removed < StandardError; end

    GUIDE = 'plugins/pervoka_achievement/docs/V2_MIGRATION.md'.freeze

    class << self
      def removed!(interface)
        raise Removed, "PervokaAchievement 2.0 removed #{interface}. Migrate or disable the plugin that uses it; " \
                       "see #{GUIDE}"
      end

      # @return [Object] always `result`, so a shim can end with this call
      def ignored(interface, result = nil)
        first = LOCK.synchronize { REPORTED.add?(interface) }
        Rails.logger.error("PervokaAchievement legacy_call #{interface} removed_in_v2") if first
        result
      end

      def reset!
        LOCK.synchronize { REPORTED.clear }
      end
    end

    LOCK = Mutex.new
    REPORTED = Set.new
    private_constant :LOCK, :REPORTED
  end
end
