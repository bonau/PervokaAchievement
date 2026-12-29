PervokaAchievement
==================

[![CI](https://github.com/bonau/PervokaAchievement/workflows/CI/badge.svg)](https://github.com/bonau/PervokaAchievement/actions/workflows/ci.yml)
[![CodeQL](https://github.com/bonau/PervokaAchievement/workflows/CodeQL%20Analysis/badge.svg)](https://github.com/bonau/PervokaAchievement/actions/workflows/codeql.yml)
[![License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

An extensible achievement system for Redmine. Users earn achievements for completing specific actions and receive notifications when they unlock new ones.

## Features

- **21 built-in achievements** across 5 categories (Issues, Projects, Wiki, Social, General), evaluated by the same [JSON rule engine](docs/BUILTIN_RULES.md) as custom achievements
- **Achievement tiers** (Bronze, Silver, Gold) based on difficulty
- **Progress tracking** for multi-stage achievements with progress bars
- **Points & leaderboard** with admin-configurable custom point values
- **Admin panel** to enable/disable achievements and customize text
- **In-app toast notifications** when achievements are unlocked
- **Email notifications** on achievement unlock
- **REST API** (JSON) for achievements, profiles, and leaderboard
- **Plugin API** for other Redmine plugins to register and award achievements
- **Event hooks** for reacting to achievement unlocks
- **User profile integration** via Redmine view hooks
- **Public achievement profiles** (opt-in per user)
- **i18n** support (English, Traditional Chinese, Simplified Chinese, Japanese)
- **Docker** support for easy deployment
- **300+ RSpec tests** with CI/CD via GitHub Actions

## Compatibility

| Redmine | Rails | Ruby |
|---------|-------|------|
| 5.1     | 6.x   | 3.1, 3.2 |
| 6.1     | 7.2   | 3.2, 3.3, 3.4 |

## Installation

Copy the plugin to your Redmine plugins directory:

```bash
cd /path/to/redmine/plugins
git clone https://github.com/bonau/PervokaAchievement.git pervoka_achievement
```

Run the plugin migrations:

```bash
cd /path/to/redmine
bundle exec rake redmine:plugins:migrate NAME=pervoka_achievement RAILS_ENV=production
```

Restart Redmine and you're done.

## Docker

The Compose quickstart is intended for local use. Create unique values once
in a private local environment file (do not commit it). For a **new**
installation only:

```bash
umask 077
if [ ! -e .env ]; then
  (set -C; printf 'PERVOKA_DB_PASSWORD=%s\nREDMINE_SECRET_KEY_BASE=%s\n' \
    "$(openssl rand -hex 32)" "$(openssl rand -hex 64)" > .env)
fi
docker compose up -d --build
```

Visit `http://localhost:3000`. Complete Redmine's initial administrator
password change before normal use. The default bind is loopback; for a
deliberate remote deployment, set `REDMINE_BIND_ADDRESS` to an appropriate
host address and configure a trusted HTTPS reverse proxy, access controls,
and a firewall. Never expose the initial setup publicly.

**Upgrading an existing installation:** do not run the new-install secret
generation instructions over existing configuration. Back up your database,
files and configuration; supply your existing database password and
application secret before updating. PostgreSQL initializes its database
password only for a new data directory; changing the environment variable
alone does not rotate an existing role password. If you need to rotate it,
coordinate the change to the actual database role with Redmine's new
credential during maintenance. Plan application-secret rotation separately:
it invalidates existing sessions and may affect data protected with the old
key. Review the Redmine version's guidance and retain a recovery backup.
Do not delete volumes to perform an upgrade. The new default loopback bind
may require explicit configuration if you previously used remote access.


## Creating a New Achievement

**Preferred since v1.2:** create a bounded JSON rule in Administration → Custom
achievements. See [custom rules](docs/CUSTOM_RULES.md) for examples and
[the v2.0 migration guide](docs/V2_MIGRATION.md) for retiring legacy plugin
integrations. No new subclass or model patch is needed.

The following is the deprecated 1.x compatibility path only; do not use it for
new achievements. Create a model in `app/models/`:

```ruby
# app/models/first_love_achievement.rb
class FirstLoveAchievement < Achievement
  def self.category = :issue
  def self.points = 10
  def self.tier = :bronze
  def self.tags = [:milestone]

  def self.check_conditions_for(user)
    return unless user.is_a?(User)
    super(user) { |u| Issue.where(assigned_to_id: [u.id] + u.group_ids).exists? }
  end
end
```

Add a patch to trigger it:

```ruby
# lib/pervoka_achievement/patches/issue_patch.rb
module PervokaAchievement
  module Patches
    module IssuePatch
      extend ActiveSupport::Concern

      prepended do
        after_save :check_achievement
      end

      def check_achievement
        return unless saved_change_to_assigned_to_id?
        FirstLoveAchievement.check_conditions_for(assigned_to)
      end
    end
  end
end
```

Register the patch in `init.rb`:

```ruby
Issue.prepend PervokaAchievement::Patches::IssuePatch unless Issue < PervokaAchievement::Patches::IssuePatch
```

Add locale strings in `config/locales/en.yml`:

```yaml
en:
  achievement:
    first_love_achievement:
      title: First Love
      description: Assigned to at least one issue
      quote: First time's always painful.
```

## Plugin API

Other Redmine plugins can integrate with the achievement system. Class-based registration, explicit synchronous award conditions and progress calls are legacy 1.x compatibility paths; see [migration guide](docs/V2_MIGRATION.md).

```ruby
# Register an achievement
PervokaAchievement::Api.register_achievement :first_merge_request,
  category: :social, tier: :silver, points: 15

# Award it
PervokaAchievement::Api.award(:first_merge_request, user)

# Subscribe to events
PervokaAchievement::Api.on(:achievement_unlocked) do |payload|
  Rails.logger.info "#{payload[:user].login} unlocked #{payload[:achievement_class].name}"
end
```

See [docs/API.md](docs/API.md) for full API documentation.

## Roadmap

See [docs/roadmap.md](docs/roadmap.md) for the post-v1.0 direction. Completed v0.2–v1.0 milestones are in [CHANGELOG.md](CHANGELOG.md).

## License

MIT

### Custom rules (v1.2)

Administrators can create achievement conditions from committed events using the structured rule editor. See [Custom rules and migration](docs/CUSTOM_RULES.md) and the [v2.0 roadmap](docs/roadmap.md). Existing class-based integrations remain compatible in v1.x.

### Achievement viewing and event semantics (v1.3.1)

`view_achievements` is configurable in Administration → Roles and permissions.
Existing logged-in roles retain their prior access on migration; administrators may revoke it. The leaderboard lists active award holders visible under Redmine user visibility, even when their detailed profile is private. Detailed public profiles and profile links additionally require that user's opt-in (self and administrator access remain available when authorized). On fresh installations, grant this permission to the intended roles after default data is loaded.

Archived records retain their original identity and timestamps. A stored custom point override remains effective; unavailable definition points are shown as unknown and omitted from numeric totals. Restore the original trusted plugin definition to recover its metadata.

Priority Expert uses a priority strictly above the active configured default. Local calendar fields follow Redmine's displayed timezone, including its server-local fallback for users without a timezone. Custom first-event facts refer to retained history and the first observable event; previously deleted or unrecorded history cannot be inferred. If observation fails, the flag is unknown and first-event-dependent custom rules do not match. The two built-in first-issue/assignment milestones still award once on a later qualifying event if missing. Built-in and external achievement events are emitted after the award transaction commits, just as custom awards are. Transient job failures are retried with a bounded retry policy. In-process notifications are best-effort, not a durable exactly-once delivery guarantee.

### Same-page notifications (v1.4)

Foreground pages receive committed awards using bounded same-origin checks every
three seconds initially, backing off when no new awards are available. Administrators
can configure the interval or use only page-load delivery. Page-load fallback uses the same database claim/ACK
mechanism, including recovery of an unacknowledged claim after its 30-second lease.
No additional broker is required; notification visibility follows the existing
permission. See [administration guide](docs/ADMINISTRATION.md#notifications) for
limits, recovery and safe upgrade steps.
