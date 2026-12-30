require_relative '../spec_helper'

RSpec.describe PervokaAchievement::PluginDefinitions do
  it 'reads bindings lazily once per scope, without retaining them across scopes' do
    allow(AchievementIdentity).to receive(:bindings).and_return({ 'old' => 'OldType' }, { 'new' => 'NewType' })
    described_class.with_binding_snapshot do
      expect(described_class.bindings).to eq('old' => 'OldType')
      described_class.with_binding_snapshot do
        expect(described_class.bindings).to eq('old' => 'OldType')
      end
    end
    described_class.with_binding_snapshot { expect(described_class.bindings).to eq('new' => 'NewType') }
    expect(AchievementIdentity).to have_received(:bindings).twice
  end

  it 'does not cache a failed read' do
    count = 0
    allow(AchievementIdentity).to receive(:bindings) do
      count += 1
      raise ActiveRecord::StatementInvalid if count == 1
      {}
    end
    described_class.with_binding_snapshot do
      expect { described_class.bindings }.to raise_error(ActiveRecord::StatementInvalid)
      expect(described_class.bindings).to eq({})
    end
    expect(count).to eq(2)
  end
end
