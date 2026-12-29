require_relative '../spec_helper'

RSpec.describe PervokaAchievement::NotificationSettings do
  it 'uses only the documented choices and defaults safely for malformed settings' do
    described_class::INTERVALS.each do |value|
      allow(Setting).to receive(:plugin_pervoka_achievement).and_return('notification_poll_interval' => value.to_s)
      expect(described_class.poll_interval).to eq(value)
    end
    [nil, {}, { 'notification_poll_interval' => '-1' },
     { 'notification_poll_interval' => '0abc' }, { 'notification_poll_interval' => ['0'] }].each do |bad|
      allow(Setting).to receive(:plugin_pervoka_achievement).and_return(bad)
      expect(described_class.poll_interval).to eq(3)
    end
  end
end
