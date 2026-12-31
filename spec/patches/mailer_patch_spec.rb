require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe PervokaAchievement::Patches::MailerPatch, type: :model do
  fixtures :users, :email_addresses

  let(:user) { User.find(2) }
  let(:achievement) { Achievement.create(type: 'FirstLoveAchievement', user: user) }

  before { ActionMailer::Base.deliveries.clear }

  describe 'Mailer.achievement_unlocked' do
    it 'responds to achievement_unlocked' do
      expect(Mailer).to respond_to(:achievement_unlocked)
    end

    it 'creates a mail object' do
      mail = Mailer.achievement_unlocked(user, achievement)
      expect(mail).not_to be_nil
    end

    it 'sends to the correct user email' do
      mail = Mailer.achievement_unlocked(user, achievement)
      expect(mail.to).to eq [user.mail]
    end

    it 'has a non-empty subject' do
      mail = Mailer.achievement_unlocked(user, achievement)
      expect(mail.subject).to be_present
    end

    it 'resolves a scalar ID without a record in the job arguments' do
      expect(Mailer.achievement_unlocked(user, achievement.id).subject).to eq(Mailer.achievement_unlocked(user, achievement).subject)
      expect(ActiveJob::Arguments.serialize([user, achievement.id]).last).to eq(achievement.id)
    end

    it 'respects user language setting' do
      user.update_attribute(:language, 'zh-TW')
      mail = Mailer.achievement_unlocked(user, achievement)
      expect(mail).not_to be_nil
    end
  end

  describe 'Achievement after_create callback' do
    it 'enqueues the actual mail job with a scalar award ID and still accepts a record' do
      job_class = Mailer.delivery_job
      previous = job_class.queue_adapter
      adapter = ActiveJob::QueueAdapters::TestAdapter.new
      job_class.queue_adapter = adapter
      record = Achievement.create!(type: 'CloseProjectAchievement', user: user)
      job = adapter.enqueued_jobs.find { |entry| entry[:args][1] == 'achievement_unlocked' }
      expect(job).to be_present
      expect(job[:args].to_json).not_to include('CloseProjectAchievement')
      args = ActiveJob::Arguments.deserialize(job[:args]).last.fetch(:args)
      expect(args).to eq([user, record.id])
      old_args = ActiveJob::Arguments.deserialize(ActiveJob::Arguments.serialize([user, record]))
      expect(Mailer.achievement_unlocked(*old_args).subject).to eq(Mailer.achievement_unlocked(*args).subject)
    ensure
      job_class.queue_adapter = previous
    end

    it 'triggers mail delivery' do
      mail_double = double(deliver_later: nil)
      allow(Mailer).to receive(:achievement_unlocked).and_return(mail_double)

      Achievement.create(type: 'CloseProjectAchievement', user: user)

      expect(Mailer).to have_received(:achievement_unlocked).with(user, kind_of(Integer))
    end
  end
end
