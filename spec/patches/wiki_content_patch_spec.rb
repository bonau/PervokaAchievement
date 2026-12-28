require File.expand_path('../../spec_helper', __FILE__)

RSpec.describe PervokaAchievement::Patches::WikiContentPatch, type: :model do
  fixtures :users, :projects, :wikis, :wiki_pages, :wiki_contents,
           :roles, :members, :member_roles, :enabled_modules

  let(:user) { User.find(2) }
  let(:content) { WikiContent.find(1) }

  it 'retains the legacy direct check' do
    expect(WikiEditorAchievement).to receive(:check_conditions_for).with(content)
    content.check_achievement
  end

  it 'publishes a minimal committed edit event for the wiki author' do
    allow(PervokaAchievement::DomainEventJob).to receive(:perform_later)
    content.update!(author: user, text: 'Synthetic wiki update', comments: 'Synthetic note')
    expect(PervokaAchievement::DomainEventJob).to have_received(:perform_later).once
      .with('wiki.updated', {
        'actor_id' => user.id, 'subject_id' => content.id, 'occurred_at' => kind_of(String),
        'schema_version' => PervokaAchievement::RuleCatalog::SCHEMA_VERSION, 'event_id' => kind_of(String)
      })
  end

  it 'publishes on the first saved wiki content as well' do
    allow(PervokaAchievement::DomainEventJob).to receive(:perform_later)
    page = WikiPage.create!(wiki: content.page.wiki, title: 'SyntheticAchievementPage')
    first_content = WikiContent.create!(page: page, author: user, text: 'Synthetic first content')
    expect(PervokaAchievement::DomainEventJob).to have_received(:perform_later).once
      .with('wiki.updated', {
        'actor_id' => user.id, 'subject_id' => first_content.id, 'occurred_at' => kind_of(String),
        'schema_version' => PervokaAchievement::RuleCatalog::SCHEMA_VERSION, 'event_id' => kind_of(String)
      })
  end

  it 'does not enqueue a rolled-back wiki edit' do
    expect(PervokaAchievement::DomainEventJob).not_to receive(:perform_later)
    WikiContent.transaction(requires_new: true) do
      content.update!(author: user, text: 'Rolled back')
      raise ActiveRecord::Rollback
    end
  end

  it 'does not reject a saved wiki edit when enqueue raises' do
    allow(PervokaAchievement::DomainEventJob).to receive(:perform_later).and_raise('queue unavailable')
    expect(content.update!(author: user, text: 'Still saved')).to be(true)
    expect(content.reload.text).to eq('Still saved')
  end
end
