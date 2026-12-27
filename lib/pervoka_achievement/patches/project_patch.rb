module PervokaAchievement
  module Patches
    module ProjectPatch
      extend ActiveSupport::Concern

      def close
        Project.transaction do
          result = super
          DomainEvents.project_transition(self, 'project.closed', Project::STATUS_CLOSED)
          result
        end
      end

      def reopen
        Project.transaction do
          result = super
          DomainEvents.project_transition(self, 'project.reopened', Project::STATUS_ACTIVE)
          result
        end
      end
    end
  end
end
