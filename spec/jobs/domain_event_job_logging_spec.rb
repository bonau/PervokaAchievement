require_relative '../spec_helper'

# Uses the real Active Job log subscriber and a real logger.
RSpec.describe PervokaAchievement::DomainEventJob, type: :job do
  fixtures :users, :email_addresses

  let(:output) { StringIO.new }
  let(:sentinel) { 'private-fact-7261' }
  let(:packet) do
    { 'actor_id' => 2, 'subject_id' => 1, 'occurred_at' => Time.current.utc.iso8601(6), 'schema_version' => 4,
      'event_id' => SecureRandom.uuid, 'plugin_definitions' => [], 'note' => sentinel }
  end

  around do |example|
    loggers = [ActiveJob::Base.logger, Rails.logger]
    queue = described_class.queue_adapter
    # Also performs scheduled jobs at once, so retries run to the end.
    described_class.queue_adapter = ActiveJob::QueueAdapters::TestAdapter.new.tap do |adapter|
      adapter.perform_enqueued_jobs = adapter.perform_enqueued_at_jobs = true
    end
    logger = ActiveSupport::Logger.new(output)
    logger.level = Logger::DEBUG
    ActiveJob::Base.logger = Rails.logger = logger
    example.run
  ensure
    ActiveJob::Base.logger, Rails.logger = loggers
    described_class.queue_adapter = queue
    described_class.log_arguments = false
  end

  before do
    allow(Redmine::Plugin).to receive(:installed?).and_call_original
    allow(Redmine::Plugin).to receive(:installed?).with('sample_plugin').and_return(true)
    PervokaAchievement::Api.define_event('sample_plugin.note.added', fields: { 'note' => 'string' })
  end

  after { PervokaAchievement::Api.reset! }

  def run_queue
    described_class.perform_later('sample_plugin.note.added', packet)
  end

  it 'keeps event facts out of the enqueue and perform lines' do
    run_queue
    expect(output.string).to include('Enqueued PervokaAchievement::DomainEventJob', 'Performing PervokaAchievement::DomainEventJob',
                                     'Performed PervokaAchievement::DomainEventJob')
    expect(output.string).not_to include(sentinel)
  end

  it 'keeps event facts out of the retry and failure lines' do
    allow(User).to receive(:transaction).and_raise(ActiveRecord::Deadlocked, 'synthetic deadlock')
    expect { run_queue }.to raise_error(ActiveRecord::Deadlocked)
    allow(User).to receive(:transaction).and_raise(IOError, 'synthetic failure')
    expect { run_queue }.to raise_error(IOError)
    expect(output.string).to include('Retrying PervokaAchievement::DomainEventJob', 'Stopped retrying PervokaAchievement::DomainEventJob',
                                     'Error performing PervokaAchievement::DomainEventJob')
    expect(output.string).not_to include(sentinel)
  end

  it 'would show them with the Active Job default (control)' do
    described_class.log_arguments = true
    run_queue
    expect(output.string).to include(sentinel)
  end
end
