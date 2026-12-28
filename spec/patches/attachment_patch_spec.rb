require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe PervokaAchievement::Patches::AttachmentPatch, type: :model do
  fixtures :users, :projects, :attachments

  let(:attachment) { Attachment.find(8) }
  let(:user)       { User.find(2) }

  describe '#check_achievement' do
    it 'is defined on Attachment' do
      expect(attachment).to respond_to(:check_achievement)
    end

    it 'delegates to AttachAPictureAchievement.check_conditions_for with self' do
      expect(AttachAPictureAchievement).to receive(:check_conditions_for).with(attachment)
      attachment.check_achievement
    end
  end

  describe 'committed attachment events' do
    it 'waits for a container and publishes only the eligibility facts on assignment' do
      allow(PervokaAchievement::DomainEventJob).to receive(:perform_later)
      project = attachment.container
      attachment.update!(container: nil)
      expect(PervokaAchievement::DomainEventJob).not_to have_received(:perform_later)

      project.attachments << attachment

      expect(PervokaAchievement::DomainEventJob).to have_received(:perform_later).once
        .with('attachment.saved', {
          'actor_id' => user.id, 'subject_id' => attachment.id, 'occurred_at' => kind_of(String),
        'schema_version' => PervokaAchievement::RuleCatalog::SCHEMA_VERSION, 'event_id' => kind_of(String),
          'image_in_project' => false, 'paperwork_eligible' => true
        })
    end

    it 'publishes the image condition without including filename or description' do
      expect(PervokaAchievement::DomainEventJob).to receive(:perform_later)
        .with('attachment.saved', {
          'actor_id' => user.id, 'subject_id' => attachment.id, 'occurred_at' => kind_of(String),
        'schema_version' => PervokaAchievement::RuleCatalog::SCHEMA_VERSION, 'event_id' => kind_of(String),
          'image_in_project' => true, 'paperwork_eligible' => false
        })
      attachment.update!(filename: 'sample.png', description: 'Example description')
    end

    it 'does not enqueue when the attachment save rolls back' do
      expect(PervokaAchievement::DomainEventJob).not_to receive(:perform_later)
      Attachment.transaction(requires_new: true) do
        attachment.update!(description: 'Rolled back')
        raise ActiveRecord::Rollback
      end
    end

    it 'does not reject a committed attachment update if enqueue fails' do
      allow(PervokaAchievement::DomainEventJob).to receive(:perform_later).and_raise('queue unavailable')
      expect(attachment.update!(description: 'Still saved')).to be(true)
      expect(attachment.reload.description).to eq('Still saved')
    end
  end
end
