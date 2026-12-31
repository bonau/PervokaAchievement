require 'digest'

module PervokaAchievement
  module DeploymentSecret
    UNSAFE_DIGEST = 'f476db6a3a53eb7b5ab9e9be410f44b8e10dd8326322426b879c9ba87d2fa6c3'.freeze

    def self.validate!(environment = ENV, resolved_secret: nil)
      values = environment.values_at('SECRET_KEY_BASE', 'REDMINE_SECRET_KEY_BASE') + [resolved_secret]
      return unless values.compact.any? { |value| Digest::SHA256.hexdigest(value) == UNSAFE_DIGEST }

      raise ArgumentError, 'Set a unique application secret before starting Redmine. See the Docker installation guide.'
    end
  end
end
