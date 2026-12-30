require_relative '../spec_helper'
require 'tmpdir'
require_relative '../../lib/pervoka_achievement/legacy_inventory'
require 'fileutils'

RSpec.describe PervokaAchievement::LegacyInventory do
  it 'finds migration tokens without executing or printing plugin source' do
    Dir.mktmpdir do |root|
      File.write(File.join(root, 'code.rb'), "raise 'private data'\nApi.register_achievement(:old)\nFirstCommentAchievement.check_conditions_for(user)\npayload[:achievement_class]\ncheck_achievement\nclass Example < Achievement; end\n")
      File.write(File.join(root, 'new.rb'), "Api.define_event('sample_plugin.issue.created')\n")
      File.symlink(File.join(root, 'code.rb'), File.join(root, 'symlink.rb'))
      result = described_class.scan(root)
      expect(result[:findings].map(&:last)).to include('register_achievement', 'FirstCommentAchievement', 'check_conditions_for', 'achievement_class', 'check_achievement', '< Achievement')
      expect(result[:findings].map(&:first).uniq).to eq(['code.rb'])
      expect(result.inspect).not_to include('private data')
    end
  end

  it 'covers dynamic and multiline subclass syntax and Jbuilder templates with correct line numbers' do
    Dir.mktmpdir do |root|
      File.write(File.join(root, 'legacy.rb'), "Class.new(Achievement)\nClass.new(::Achievement)\nAchievement.registered_achievements\nclass Legacy <\n  ::Achievement\nend\n")
      File.write(File.join(root, 'legacy.json.jbuilder'), "json.type payload[:achievement_class]\n")
      result = described_class.scan(root)
      expect(result[:findings]).to include(
        ['legacy.rb', 1, 'Class.new(Achievement)'],
        ['legacy.rb', 2, 'Class.new(::Achievement)'],
        ['legacy.rb', 3, 'registered_achievements'],
        ['legacy.rb', 4, '< ::Achievement'],
        ['legacy.json.jbuilder', 1, 'achievement_class']
      )
    end
  end

end
