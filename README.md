# PervokaAchievement

[![CI](https://github.com/bonau/PervokaAchievement/workflows/CI/badge.svg)](https://github.com/bonau/PervokaAchievement/actions/workflows/ci.yml)
[![CodeQL](https://github.com/bonau/PervokaAchievement/workflows/CodeQL%20Analysis/badge.svg)](https://github.com/bonau/PervokaAchievement/actions/workflows/codeql.yml)
[![Release](https://img.shields.io/github/v/release/bonau/PervokaAchievement)](https://github.com/bonau/PervokaAchievement/releases/latest)

**Make everyday work in Redmine rewarding.** Turn issue tracking, wiki contributions, project work and collaboration into achievements, points and progress. Built-in and custom achievements share an asynchronous, event-driven rules engine.

[Download v2.0.2](https://github.com/bonau/PervokaAchievement/releases/tag/v2.0.2) · [Docker quickstart](#docker) · [Existing Redmine installation](#existing-redmine-installation) · [Administrator guide](docs/ADMINISTRATION.md)

## See it in action

![Achievement dashboard showing six unlocked badges and their total of 85 points](docs/screenshots/achievement-dashboard.png)

<details>
<summary>Explore progress, the leaderboard and custom-rule editor</summary>

**Track milestones.** Multi-stage custom rules and plugin achievements show progress toward their target.

![Progress toward a custom achievement](docs/screenshots/rule-progress.png)

**Celebrate together.** Unlock notifications appear on the leaderboard without interrupting work.

![Team leaderboard with live achievement notification](docs/screenshots/leaderboard-toast.png)

**Design your own achievements.** Build conditions and choose a target and points without writing Ruby.

![Editable custom-rule draft](docs/screenshots/rule-editor.png)

</details>

Screenshots use synthetic demo data in a real Redmine installation.

- 21 built-in achievements in five categories, with bronze, silver and gold tiers.
- Progress tracking, customizable points, a leaderboard and opt-in public profiles.
- In-page unlock notifications and queued email notifications.
- Visual custom-rule editor and event/definition API for trusted plugins.
- English, Traditional Chinese, Simplified Chinese and Japanese localization.

## Docker

This is the canonical installation and deployment guide for **v2.0.2**. Start here for a new local installation. The released image includes Redmine and PervokaAchievement; you do not need to build the plugin or clone the development branch.

Prerequisites: Docker Engine or Docker Desktop, Docker Compose v2, a POSIX shell, curl and OpenSSL. The published Docker image runs Redmine 7.0 with the plugin already installed. Set up locally first.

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
(set -C; printf 'COMPOSE_PATH_SEPARATOR=:\nCOMPOSE_FILE=docker-compose.yml:compose.release.yml\nPERVOKA_DB_PASSWORD=%s\nREDMINE_SECRET_KEY_BASE=%s\n' \
  "$(openssl rand -hex 32)" "$(openssl rand -hex 64)" > .env)
docker compose pull
docker compose up -d --no-build --wait --wait-timeout 300
```
<!-- /quickstart:setup -->

The database, uploaded files and themes are persisted in named volumes. Compose reads the two configuration files from your private `.env`; subsequent commands can use plain `docker compose`. Keep your `.env` private. Redmine listens only on loopback by default; the database is not exposed.

<details>
<summary>Windows, Apple Silicon, or port 3000 already in use?</summary>

- Windows: use a WSL 2 Linux shell with Docker Desktop's WSL integration and Linux containers. Run the same steps above in WSL.
- Apple Silicon: use Docker Desktop with Linux/amd64 emulation available. The override selects amd64 (no native ARM release image); performance may be lower.
- If port 3000 is occupied, edit the `redmine` service in `compose.release.yml` **before starting**, adding the following (Compose 2.24.4 or newer):

  ```yaml
      ports: !override
        - "127.0.0.1:8080:3000"
  ```

  Keep the loopback address, and open http://localhost:8080 instead. If you already started the container, run `docker compose up -d --no-build` to apply the override. Fixed container names in the release Compose file mean separate instances also need unique names and volumes.

</details>

### 2. Load Redmine's default data

Load Redmine's default trackers, statuses, priorities and roles **once on the new database**. The container has already run the plugin migrations.

<!-- quickstart:defaults -->
```bash
docker compose exec -T redmine sh -c \
  'export SECRET_KEY_BASE="$REDMINE_SECRET_KEY_BASE"; REDMINE_LANG=en bundle exec rake redmine:load_default_data RAILS_ENV=production'
```
<!-- /quickstart:defaults -->

The command reuses your configured Rails secret. To initialize in another supported locale, change REDMINE_LANG in the override and in the default-data command; [some translated tracker names affect built-in rules](docs/BUILTIN_RULES.md#tracker-names-and-locales).

### 3. First sign-in and role permissions

1. Open [http://localhost:3000](http://localhost:3000), sign in with the new Redmine database's initial `admin` / `admin` credentials, and choose a unique password when prompted.
2. Go to **Administration → Roles and permissions → Developer** (or the role your team uses).
3. Select **View achievements** in the Achievements permission group and save. Repeat for the roles you want to use achievements. Fresh default roles are loaded after plugin migrations, so this step gives them access.

You're ready to use PervokaAchievement.

### 4. Optional: try your first achievement

As administrator, create a non-admin user and a project with issue tracking and at least one tracker enabled. Add the user to the project with the Developer role. Sign in as that user and create their first issue.

On a visible page, a **Hello World** unlock notification should appear shortly after background processing succeeds. Open **Achievements** in the avatar/account menu (or [the achievements page](http://localhost:3000/achievements)) to see the award and points; refresh if the job is still processing. Visit **Leaderboard** to see the score.

Administrators can fine-tune settings and create their own achievements. Explore [Administration](docs/ADMINISTRATION.md) and [Custom rules](docs/CUSTOM_RULES.md).

### 5. Everyday container commands

Run these in your installation directory. The `.env` file selects the published-image configuration.

<!-- quickstart:operations -->
```bash
docker compose ps
docker compose logs --tail=50 redmine
docker compose exec -T redmine sh -c \
  'export SECRET_KEY_BASE="$REDMINE_SECRET_KEY_BASE"; bundle exec rails runner "puts Redmine::Plugin.find(:pervoka_achievement).version"'
```
<!-- /quickstart:operations -->

Stop or restart without deleting the persisted data:

<!-- quickstart:restart -->
```bash
docker compose stop
docker compose up -d --no-build --wait --wait-timeout 300
```
<!-- /quickstart:restart -->

Never use `down --volumes` for ordinary maintenance or upgrades: it deletes the stored database and files.

## Existing Redmine installation

Compatibility CI covers Redmine 5.1 (Ruby 3.1/3.2) and 6.1 (Ruby 3.2/3.3/3.4), with PostgreSQL and the tested MySQL combination. The published image uses Redmine 7.0 and is verified by the browser quickstart above.

Use a supported, backed-up existing Redmine and install the **tagged release archive**, not the current development checkout. Stop web and job workers before migration. From the Redmine root, with correct ownership and credentials:

```bash
# For an installation where the plugin is not already present:
curl -fL https://github.com/bonau/PervokaAchievement/releases/download/v2.0.2/pervoka_achievement-v2.0.2.tar.gz -o /tmp/pervoka_achievement-v2.0.2.tar.gz
tar -xzf /tmp/pervoka_achievement-v2.0.2.tar.gz -C plugins
bundle exec rake redmine:plugins:migrate NAME=pervoka_achievement RAILS_ENV=production
```

The plugin has no additional runtime gems, so there is no plugin-specific `bundle install`. Restart Redmine and workers using the Redmine service account and existing Rails secret. On existing databases, the permission migration grants `view_achievements` to existing non-anonymous roles; review and revoke it for roles that should not see achievements. On a fresh database, load default data first, then follow [step 3](#3-first-sign-in-and-role-permissions). Keep existing default data in place on upgrades.

## Upgrading safely

- **Before any 2.x upgrade from 1.x:** [read the v2 migration guide](docs/V2_MIGRATION.md). Unmigrated plugins that register or subclass the old achievement classes prevent boot. Drain old mail jobs and stop web and workers together as directed.
- **Before upgrading from a version earlier than 2.0.1:** [read the mandatory application-secret warning](https://github.com/bonau/PervokaAchievement/releases/tag/v2.0.1). Replace the former example secret with a unique `openssl rand -hex 64` value before boot; all users must sign in again. Keep the new secret consistent across web and workers, and review protected-data recovery with your Redmine version. Do **not** rotate the database password at the same time.
- Back up the database, uploaded files and private configuration, and test restoration. Preserve existing volume names and Compose project name. Keep the existing database password and valid application secret. Changing PostgreSQL's environment variable does not rotate a role in an existing data directory.
- For a Compose upgrade, review the target release's configuration changes, update the pinned image tag in the override, pull and start with the same Compose files and volumes. Test in a disposable copy first. Do not overwrite an existing `.env`, load default data again, or delete volumes.
- The documented Docker setup is loopback-only. For remote access, deliberately configure a trusted HTTPS reverse proxy, access controls, firewall and backups. Use a persistent Active Job backend with running workers if queued work must survive restarts. See [known limits](docs/KNOWN_LIMITS.md).

The old `start.sh` helper is not maintained as the installation guide. Use the Compose commands above instead. Uninstalling or migrating to version 0 can remove plugin tables and award history; back up before considering it.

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
