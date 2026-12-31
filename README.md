# PervokaAchievement

[![CI](https://github.com/bonau/PervokaAchievement/workflows/CI/badge.svg)](https://github.com/bonau/PervokaAchievement/actions/workflows/ci.yml)
[![CodeQL](https://github.com/bonau/PervokaAchievement/workflows/CodeQL%20Analysis/badge.svg)](https://github.com/bonau/PervokaAchievement/actions/workflows/codeql.yml)
[![Release](https://img.shields.io/github/v/release/bonau/PervokaAchievement)](https://github.com/bonau/PervokaAchievement/releases/latest)

**Make everyday work in Redmine rewarding.** Turn issue tracking, wiki contributions, project work and collaboration into achievements, points and progress. Built-in and custom achievements share an asynchronous, event-driven rules engine.

[Download v2.0.2](https://github.com/bonau/PervokaAchievement/releases/tag/v2.0.2) · [Docker quickstart](#docker) · [Existing Redmine installation](#existing-redmine-installation) · [Administrator guide](docs/ADMINISTRATION.md)

## See it in action

![Achievement cards with unlocked awards, 55 total points, difficulty tiers and tags](docs/screenshots/achievement-dashboard.png)

**Make progress visible.** Built-in and custom achievements show the conditions, point values and progress toward the next award.

![Achievement cards with a custom rule at one of two qualifying events](docs/screenshots/rule-progress.png)

**Celebrate together.** A live unlock notification appears on the leaderboard, without leaving the page.

![Leaderboard showing ranked scores and an in-page achievement notification](docs/screenshots/leaderboard-toast.png)

<details>
<summary>See the visual custom-rule editor</summary>

![Custom achievement editor with two conditions and a two-event target](docs/screenshots/rule-editor.png)

</details>

Screenshots are unmodified Chrome captures from the [v2.0.2 browser acceptance run](https://github.com/bonau/PervokaAchievement/actions/runs/52929670111), using isolated Redmine 6.1 and synthetic users/projects. The tested source tree is identical to v2.0.2.

- 21 built-in achievements in five categories, with bronze, silver and gold tiers.
- Progress bars, configurable points, a leaderboard and opt-in public profiles.
- Live in-page unlock notifications and queued email notifications.
- A visual custom-rule editor; an event and definition API for trusted plugins.
- English, Traditional Chinese, Simplified Chinese and Japanese localization.

## Docker

This is the canonical installation and deployment guide for **v2.0.2**. Start here for a new local installation. The released image includes Redmine and PervokaAchievement; you do not need to build the plugin or clone the development branch.

Prerequisites: Docker Engine (or Docker Desktop), Docker Compose v2, a POSIX shell, curl and OpenSSL. The released image is Linux/amd64; on other architectures, compatible emulation is required (native ARM images are not published). Port 3000 must be free. Keep initial setup on your own computer, not on a public address.

### 1. Start with an empty directory

Run the following in a **new empty directory**, not an existing installation. The Compose file is taken from the stable tag and the override selects the matching published image and English UI for this walkthrough.

<!-- quickstart:setup -->
```bash
mkdir pervoka-demo
cd pervoka-demo
curl -fL https://raw.githubusercontent.com/bonau/PervokaAchievement/v2.0.2/docker-compose.yml -o docker-compose.yml
cat > compose.release.yml <<'YAML'
services:
  redmine:
    image: ghcr.io/bonau/pervokaachievement:2.0.2
    platform: linux/amd64
    environment:
      REDMINE_LANG: en
YAML
umask 077
(set -C; printf 'PERVOKA_DB_PASSWORD=%s\nREDMINE_SECRET_KEY_BASE=%s\n' \
  "$(openssl rand -hex 32)" "$(openssl rand -hex 64)" > .env)
docker compose -f docker-compose.yml -f compose.release.yml pull
docker compose -f docker-compose.yml -f compose.release.yml up -d --no-build --wait --wait-timeout 300
```
<!-- /quickstart:setup -->

The database, uploaded files and themes are persisted in named volumes. The database has no published port; Redmine listens on loopback by default. Do not commit or share the private `.env` file. The release's Compose file declares fixed container names, so use a single instance or customize names and ports deliberately if running more than one.

### 2. Load Redmine's default data

A running server is not the same as an initialized Redmine. Load default trackers, statuses, priorities, roles and other settings **once, on the new database**. Do this even though the plugin migrations have already run at container startup.

<!-- quickstart:defaults -->
```bash
docker compose -f docker-compose.yml -f compose.release.yml exec -T redmine sh -c \
  'export SECRET_KEY_BASE="$REDMINE_SECRET_KEY_BASE"; REDMINE_LANG=en bundle exec rake redmine:load_default_data RAILS_ENV=production'
```
<!-- /quickstart:defaults -->

The export is intentional: a new `docker compose exec` process does not inherit the entrypoint's exported Rails secret. Reuse the configured secret, rather than generating another one. For other supported languages choose the corresponding Redmine locale consistently.

Open [http://localhost:3000](http://localhost:3000). On the new database only, sign in with Redmine's initial `admin` / `admin` account and set a unique password immediately when prompted.

### 3. Grant normal users permission

Fresh default roles were created *after* the plugin migration. Do not assume ordinary users already have access.

1. As administrator, go to **Administration → Roles and permissions → Developer** (or the intended role).
2. Enable **View achievements** in the Achievements permission group and save. Repeat for other intended roles. Grant Non member only if you intend logged-in non-members to have access; anonymous users cannot use it.
3. Create a non-admin user in **Administration → Users**. Create a project with issue tracking enabled, select at least one tracker, and add that user as a member with the Developer role.
4. Sign out, sign in as the ordinary user, and create their first issue. Open **Achievements** in the account menu (on Redmine 7, open the user avatar menu), or go to [http://localhost:3000/achievements](http://localhost:3000/achievements). Allow background processing a moment, then reload if necessary: **Hello World** should appear once. Open **Leaderboard** to see the user's score.

Visit **Administration → Achievement Settings** to adjust points, titles and enabled achievements, or create a custom rule. See the [administration guide](docs/ADMINISTRATION.md) for privacy, notification and role policies, and [custom rules](docs/CUSTOM_RULES.md) for examples.

### 4. Everyday container commands

Use the same two Compose files whenever operating this installation, so the published image remains selected.

<!-- quickstart:operations -->
```bash
docker compose -f docker-compose.yml -f compose.release.yml ps
docker compose -f docker-compose.yml -f compose.release.yml logs --tail=50 redmine
docker compose -f docker-compose.yml -f compose.release.yml exec -T redmine sh -c \
  'export SECRET_KEY_BASE="$REDMINE_SECRET_KEY_BASE"; bundle exec rails runner "puts Redmine::Plugin.find(:pervoka_achievement).version"'
```
<!-- /quickstart:operations -->

Stop or restart without deleting the persisted data:

<!-- quickstart:restart -->
```bash
docker compose -f docker-compose.yml -f compose.release.yml stop
docker compose -f docker-compose.yml -f compose.release.yml up -d --no-build --wait --wait-timeout 300
```
<!-- /quickstart:restart -->

Never use `down --volumes` for ordinary maintenance or upgrades: it deletes the stored database and files.

## Existing Redmine installation

The plugin's compatibility CI covers Redmine 5.1 (Ruby 3.1/3.2) and 6.1 (Ruby 3.2/3.3/3.4), including PostgreSQL and MySQL on the tested matrix. The Docker quickstart runs the exact published image; do not assume other Redmine/Ruby combinations are tested simply because a container builds.

Use a supported, backed-up existing Redmine and install the **tagged release archive**, not the current development checkout. Stop web and job workers before migration. From the Redmine root, with correct ownership and credentials:

```bash
# For an installation where the plugin is not already present:
curl -fL https://github.com/bonau/PervokaAchievement/releases/download/v2.0.2/pervoka_achievement-v2.0.2.tar.gz -o /tmp/pervoka_achievement-v2.0.2.tar.gz
tar -xzf /tmp/pervoka_achievement-v2.0.2.tar.gz -C plugins
bundle exec rake redmine:plugins:migrate NAME=pervoka_achievement RAILS_ENV=production
```

Restart Redmine and workers. If the host is a fresh Redmine, initialize its default data before granting `view_achievements` as described in [step 3](#3-grant-normal-users-permission). On an existing database, do not reload default data. Use the Redmine service account and the same Rails secret as the server.

## Upgrading safely

- **Before any 2.x upgrade from 1.x:** [read the v2 migration guide](docs/V2_MIGRATION.md). Unmigrated plugins that register or subclass the old achievement classes prevent boot. Drain old mail jobs and stop web and workers together as directed.
- **Before upgrading from a version earlier than 2.0.1:** [read the mandatory application-secret warning](https://github.com/bonau/PervokaAchievement/releases/tag/v2.0.1). Replace the former example secret with a unique `openssl rand -hex 64` value before boot; all users must sign in again. Keep the new secret consistent across web and workers, and review protected-data recovery with your Redmine version. Do **not** rotate the database password at the same time.
- Back up the database, uploaded files and private configuration, and test restoration. Preserve existing volume names and Compose project name. Keep the existing database password and valid application secret. Changing PostgreSQL's environment variable does not rotate a role in an existing data directory.
- For a Compose upgrade, review the target release's configuration changes, update the pinned image tag in the override, pull and start with the same Compose files and volumes. Test in a disposable copy first. Do not overwrite an existing `.env`, load default data again, or delete volumes.
- The documented Docker setup is loopback-only. For remote access, deliberately configure a trusted HTTPS reverse proxy, access controls, firewall and backups. Use a persistent Active Job backend with running workers if queued work must survive restarts. See [known limits](docs/KNOWN_LIMITS.md).

## Learn more

| Task | Current reference |
| --- | --- |
| Manage roles, points, visibility and notifications | [Administration](docs/ADMINISTRATION.md) |
| Explore the 21 built-in rules | [Built-in rules](docs/BUILTIN_RULES.md) |
| Create achievements without writing Ruby | [Custom rules](docs/CUSTOM_RULES.md) |
| Integrate plugins or consume JSON endpoints | [API](docs/API.md) |
| Migrate a 1.x extension | [v2 migration](docs/V2_MIGRATION.md) |
| Understand delivery, privacy and scaling limits | [Known limits](docs/KNOWN_LIMITS.md) |
| Test and maintain the project | [Release checks](docs/RELEASE_CHECKS.md) |
| Review previous releases and historical plans | [Changelog](CHANGELOG.md) · [Archive](docs/archive/README.md) |

MIT license.
