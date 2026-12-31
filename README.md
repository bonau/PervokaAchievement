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
application secret before updating, **except if it is the former example value**.
Starting in v2.0.1, Redmine production boot rejects that value, regardless of
whether it comes from the environment or Redmine configuration. Before the
upgrade, generate a unique value with `openssl rand -hex 64`, then replace only
the application secret in your private configuration (for Compose, the
`REDMINE_SECRET_KEY_BASE` entry in the existing `.env`). Deploy the same new
secret to all web and worker processes; all users must sign in again.
Do not change the database password as part of this rotation.

PostgreSQL initializes its database
password only for a new data directory; changing the environment variable
alone does not rotate an existing role password. If you need to rotate it,
coordinate the change to the actual database role with Redmine's new
credential during maintenance. Plan application-secret rotation separately:
it invalidates existing sessions and may affect data protected with the old
key. Review the Redmine version's guidance and retain a recovery backup.
Do not delete volumes to perform an upgrade. The new default loopback bind
may require explicit configuration if you previously used remote access.


## Creating a New Achievement

Create a rule in **Administration → Achievement Settings → Custom achievements**. It needs no
code: choose an event and a condition. See [custom rules](docs/CUSTOM_RULES.md) for examples.

## Plugin API

Other Redmine plugins define achievements as data and report events. Awards are made in the
background, after the change of the user has been committed.

```ruby
# In init.rb, after Redmine::Plugin.register
PervokaAchievement::Api.define_event 'my_plugin.review.completed', fields: { 'lines' => 'number' }
PervokaAchievement::Api.define_achievement 'my_plugin:careful_reviewer',
  event: 'my_plugin.review.completed', condition: { 'field' => 'lines', 'op' => 'gte', 'value' => 100 },
  category: :social, tier: :silver, points: 15

# Where it happens
PervokaAchievement::Api.emit 'my_plugin.review.completed', user: user, subject_id: review.id, facts: { 'lines' => 120 }

# Subscribe to awards
PervokaAchievement::Api.on(:achievement_unlocked) do |payload|
  Rails.logger.info "#{payload[:user].login} unlocked #{payload[:achievement_key]}"
end
```

See [docs/API.md](docs/API.md) for the full documentation. v2.0 removed the 1.x interface
(achievement classes, `register_achievement`, `award`, `increment_progress`). Read the
[migration guide](docs/V2_MIGRATION.md) **before** you upgrade a Redmine with such plugins: it does
not start until they are migrated or disabled.

## Known limits

See [docs/KNOWN_LIMITS.md](docs/KNOWN_LIMITS.md) for what the plugin does not guarantee, and what you can do about it.

## Roadmap

See [docs/roadmap.md](docs/roadmap.md) for the way from v1.0 to v2.0. Completed milestones are in [CHANGELOG.md](CHANGELOG.md).

## License

MIT

### Custom rules (v1.2)

Administrators can create achievement conditions from committed events using the structured rule editor. See [Custom rules](docs/CUSTOM_RULES.md).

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
