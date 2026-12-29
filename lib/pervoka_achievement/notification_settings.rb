module PervokaAchievement
  module NotificationSettings
    INTERVALS = [0, 3, 5, 10, 15, 30, 60].freeze
    DEFAULT_INTERVAL = 3

    def self.poll_interval
      settings = Setting.plugin_pervoka_achievement
      raw = settings.is_a?(Hash) ? settings['notification_poll_interval'] : nil
      INTERVALS.find { |interval| interval.to_s == raw.to_s } || DEFAULT_INTERVAL
    end
  end
end
