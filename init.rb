require_relative 'lib/pervoka_achievement/deployment_secret'
if Rails.env.production?
  PervokaAchievement::DeploymentSecret.validate!(ENV, resolved_secret: Rails.application.secret_key_base)
end

Redmine::Plugin.register :pervoka_achievement do
  name 'Pervoka Achievement plugin'
  author 'munouzin'
  description 'An extensible achievement system for redmine, a fantastic project management web application.'
  version '2.0.1'
  url 'https://github.com/bonau/PervokaAchievement'
  author_url 'https://github.com/bonau'
  settings default: { 'notification_poll_interval' => '3' }, partial: 'settings/pervoka_achievement'

  project_module :pervoka_achievement do
    permission :view_achievements, { achievements: [:index, :show, :leaderboard], achievement_notifications: [:claim, :acknowledge] }, require: :loggedin, read: true
  end

  menu :account_menu, :achievements, {controller: 'achievements', action: 'index'},
    caption: :"achievement.list_caption", first: true,
    if: Proc.new { User.current.allowed_to?(:view_achievements, nil, global: true) }
  menu :admin_menu, :achievements, {controller: 'admin_achievements', action: 'index'}, caption: :label_achievement_admin
end

require_relative 'lib/pervoka_achievement/hooks/views_users_hook'

# Apply patches directly — Redmine's PluginLoader already executes init.rb
# inside a Rails.application.config.to_prepare callback, so registering a
# nested to_prepare block causes the patches to never fire in production
# (Rails 7.2 only runs to_prepare once and ignores callbacks added mid-pass).
User.prepend PervokaAchievement::Patches::UserPatch unless User < PervokaAchievement::Patches::UserPatch
Issue.prepend PervokaAchievement::Patches::IssuePatch unless Issue < PervokaAchievement::Patches::IssuePatch
Mailer.prepend PervokaAchievement::Patches::MailerPatch unless Mailer < PervokaAchievement::Patches::MailerPatch
Project.prepend PervokaAchievement::Patches::ProjectPatch unless Project < PervokaAchievement::Patches::ProjectPatch
Attachment.prepend PervokaAchievement::Patches::AttachmentPatch unless Attachment < PervokaAchievement::Patches::AttachmentPatch
Journal.prepend PervokaAchievement::Patches::JournalPatch unless Journal < PervokaAchievement::Patches::JournalPatch
WikiContent.prepend PervokaAchievement::Patches::WikiContentPatch unless WikiContent < PervokaAchievement::Patches::WikiContentPatch
Member.prepend PervokaAchievement::Patches::MemberPatch unless Member < PervokaAchievement::Patches::MemberPatch
TimeEntry.prepend PervokaAchievement::Patches::TimeEntryPatch unless TimeEntry < PervokaAchievement::Patches::TimeEntryPatch
