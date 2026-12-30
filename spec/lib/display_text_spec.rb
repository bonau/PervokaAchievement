require_relative '../spec_helper'

RSpec.describe PervokaAchievement::DisplayText do
  it 'decodes one legacy entity layer without marking the result HTML safe' do
    value = described_class.plain('R&amp;D &lt;script&gt;')
    expect(value).to eq('R&D <script>')
    expect(value.html_safe?).to be(false)
    expect(ERB::Util.html_escape(value)).to eq('R&amp;D &lt;script&gt;')
  end

  it 'does not rewrite historical storage while exposing the plain title' do
    rule = CustomAchievementRule.create!(title: 'R&D', description: 'A & B', event_name: 'journal.created',
      condition_json: '{"always":true}')
    expect(rule.reload.display_text(:title)).to eq('R&D')
    expect(rule.display_text(:description)).to eq('A & B')
    expect(rule.title).to eq(rule.strip_tags('R&D'))
  end
end
