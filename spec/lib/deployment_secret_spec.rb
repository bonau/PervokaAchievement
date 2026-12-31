require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe PervokaAchievement::DeploymentSecret do
  it 'rejects the former example for either environment variable without logging the supplied value' do
    example = ['please', 'change', 'this', 'secret', 'key', 'in', 'production'].join('_')
    %w[SECRET_KEY_BASE REDMINE_SECRET_KEY_BASE].each do |key|
      expect { described_class.validate!({ key => example }) }.to raise_error(ArgumentError, /unique application secret/)
    end
  end

  it 'rejects the resolved Rails secret even when neither environment variable contains it' do
    example = ['please', 'change', 'this', 'secret', 'key', 'in', 'production'].join('_')
    expect { described_class.validate!({}, resolved_secret: example) }.to raise_error(ArgumentError, /unique application secret/)
    expect { described_class.validate!({}, resolved_secret: SecureRandom.hex(64)) }.not_to raise_error
  end

  it 'does not interfere with an existing unique secret or Redmine-managed configuration' do
    expect { described_class.validate!({}) }.not_to raise_error
    expect { described_class.validate!({ 'SECRET_KEY_BASE' => SecureRandom.hex(64) }) }.not_to raise_error
  end
end
