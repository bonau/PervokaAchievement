# Changelog

All notable changes to PervokaAchievement are documented in this file.

## [2.0.2]

- `Api.emit` returns `false` for a broken or incompatible event name instead of raising an exception into the save of the caller. Damaged job packets are ignored.
- MySQL: progress and receipts of a type that differs only in letter case are never counted or changed. The event is reported as `identity_conflict`.
- `User#awarded?` is `false` for a custom rule that is not saved.
- Saving the first profile visibility setting from two tabs at once no longer fails.
- The leaderboard and the achievement pages read each kind of setting once instead of once for each row. The leaderboard keeps the same order for equal scores. REST output is unchanged.
- New: [known limits](docs/KNOWN_LIMITS.md).

## [2.0.1]

> **Important upgrade warning (v2.0.1):** Production Redmine installations still using the former example application secret will refuse to start. Before upgrading, back up the database and configuration, generate a unique secret with `openssl rand -hex 64`, and replace the effective application secret in your private configuration (for Docker Compose, `REDMINE_SECRET_KEY_BASE` in the existing `.env`). Do not overwrite the database password or regenerate the entire environment file. Deploy the same new secret to every web and worker process. All users must sign in again after rotation; review Redmine's guidance for any data protected by the old key. See the [upgrade instructions](https://github.com/bonau/PervokaAchievement/blob/v2.0.1/README.md#docker).

- Harden deployment configuration and validate administrator settings atomically.
- Keep bounded rule evaluation deterministic, avoid unnecessary rule-row locks, and consistently exclude inactive users.
- Display rule-limit warnings and keep evaluating eligible rules within the configured bound.

## [2.0.0]

Read the [migration guide](docs/V2_MIGRATION.md) before upgrading. Redmine does not start while a plugin still registers 1.x achievements.

### Removed
- Achievement subclasses, including the 21 built-in classes, `Api.register_achievement`, synchronous condition checks (`check_conditions_for`, `check_achievement`) and `payload[:achievement_class]`.
- `Api.award`, `Api.increment_progress` and `User#award` no longer award. They return `nil` and write one log line, so that they cannot fail the change of a user. `Api.registered?` and `Api.registered_keys` return `false` and `[]`.

### Changed
- The built-in achievements are immutable data. Their types, names, order, points, texts, icons and REST output are the same as in v1.6.
- Every `achievement_unlocked` payload has `achievement_key` and `achievement_definition`.
- A new award needs exactly one known identity: a defined type, compared exactly, or a custom rule.
- The settings page lists stored awards that nothing defines any more, with their number.

### Fixed
- An old award without any type shows "Archived achievement" instead of "Translation missing".
- Subscribers of `event_rejected.pervoka_achievement` and `event_failed.pervoka_achievement` now run after the open transaction has ended. On MySQL, a subscriber that ran into a deadlock could leave a source change or a delivery half saved.
- Events, award mail and `achievement_unlocked` wait for the commit of every open transaction. Inside an outer transaction with `joinable: false`, they were sent when a nested transaction ended, even if the outer one was rolled back later. Transactional tests of plugins need [one more line of setup](docs/API.md).
- Types are compared exactly on every database. On MySQL, an old award or setting in another letter case was taken for the built-in one. An award of a custom rule no longer counts as an award of its stored type.

### Upgrade notes
- No database migration and no change to stored rows since v1.6. Event schema stays at 5, and packets of every version since v1.1 are still read. You can go back to v1.6.0 without a downgrade.
- Deliver notification mail that was queued before v1.6 on the old version first.

## [1.6.0]

- Prepare for v2.0 with a read-only legacy-interface inventory, scalar achievement IDs in notification mail jobs, and a documented pre-upgrade queue drain.
- Event schema 5 captures read-only first-event candidates; the worker resolves them under its actor lock using permanent observations and microsecond timestamps. Schema 4 and older packets retain their previous interpretation. Coordinate web and worker shutdown and migration.
- Retry bounded transient database errors only after rollback; cache identity bindings within the request or job, not globally.
- Decode escaped custom labels for plain-text display while retaining existing stored values; improve mobile admin settings and warning contrast.
- All 1.x public award and registration entry points remain intact.

## [1.5.0]

### Added
- Class-free plugin interface: `Api.define_event`, `Api.define_achievement`, `Api.emit`, `Api.definition` and `Api.adopt_type!`. Conditions use the existing closed rule engine; no class, callback or SQL is accepted.
- Permanent ownership of an adopted 1.x achievement type, so a definition continues its awards, settings, progress and REST identity without rewriting them. Adoption works whichever plugin Redmine migrates first.
- Weighted progress with `increment_field`, idempotent event keys, fixed reason codes in the log and in `ActiveSupport::Notifications`.
- `achievement_key` in every `achievement_unlocked` payload. The settings page explains plugin definitions that are not active yet.

### Changed
- Notification requests no longer write the session cookie, so a late answer cannot replace the session of a new sign-in in another tab.

### Upgrade notes
- An event awards only definitions that are active both when it happens and in the worker. Event facts stay in the queue and out of the application log.
- Back up first, run `redmine:plugins:migrate` (two new tables, no change to existing rows) and deploy web and worker processes together. Event schema stays at 4. Packets queued by an older version never award a plugin definition.
- The 1.x interface is unchanged in this release and is removed in v2.0. See [migration guide](docs/V2_MIGRATION.md).

## [1.4.0]

- Deliver committed achievement notifications to foreground Redmine pages via bounded same-origin checks, retaining next-page fallback.
- Lease pending awards atomically across web processes and tabs; acknowledge after rendering and recover expired unacknowledged claims. Browser transport uses session authentication, permission checks, CSRF and text-only rendering.
- Add backward-compatible notification lease columns/indexes; preserve earned awards, historical delivery state and event schema 4.
- Document the class-free migration path and deprecations for v2.0 while keeping the 1.x compatibility contract.

## [1.3.1]

- Improve compatibility with retained historical award records and configurable achievement viewing permissions.
- Align event publication with committed transactions, serialize award/progress operations, and retry transient job failures.
- Use event-time user calendar and configured priority ordering; track first observable issue events.
- Existing earned records are retained. Administrators may revoke `view_achievements` in role settings; leaderboard visibility follows Redmine user visibility; detailed profiles retain opt-in. Unknown historical point values are excluded from numeric totals unless a stored override exists.
- Event schema 4 retains older packet compatibility for unaffected facts. Older priority and custom first-event flags are not treated as authoritative. First-event observations use retained issue/journal history and a per-user observation key; deleted or unrecorded past events cannot be reconstructed. First-event flags are strict for custom rules; the two built-in milestones can still award on a later qualifying event. Unavailable first-event observations do not match custom conditions that reference them.

## [1.3.0]

### Changed
- All 21 built-in achievements now evaluate through the same bounded JSON rule engine as custom rules. The code-owned seed manifest preserves the legacy achievement identities, localized presentation, settings, scores and progress.
- New committed event packets expose normalized tracker names, due-date distance, local hour/weekday and existing snapshot aggregates. Legacy v1.1 and v1.2 conditions remain closed JSON trees, not a secondary Ruby dispatch path.
- The administration list identifies built-in rules and their events. Existing custom rules and the 1.x explicit legacy award interface remain compatible.

### Upgrade notes
- No additional database migration is needed after v1.2. Back up first, stop and drain older workers, and deploy web and worker processes together: v1.3 emits schema 3 snapshots; v1.3 workers also accept existing schema 2 custom/builtin events and unversioned v1.1 builtin events. A v1.2 worker does not understand schema 3.
- Old STI classes remain a compatibility projection, not the normal event evaluation path. Preserve existing record IDs, timestamps, notification state, overrides and progress. See [Built-in rules](docs/BUILTIN_RULES.md).

## [1.2.0]

### Added
- Administrator-owned custom achievements with a visual nested JSON rule editor and immutable enabled conditions.
- Typed, bounded comparisons and named snapshot aggregates; event-count progress is idempotent across job retries.
- Custom rule identities, awards, progress, score, profile, mail, toast and REST presentation without dynamic achievement classes.

### Upgrade notes
- Back up the database and apply plugin migrations before starting new workers. Existing 1.x award records and APIs remain compatible. Drain old workers in the normal upgrade process; old queued events still evaluate built-in rules but do not evaluate newly created custom rules.
- Rules start accruing only after enablement; disabling stops queued evaluation without deleting prior awards or progress. Read [Custom rules](docs/CUSTOM_RULES.md) for migration, bounds and limitations.
- Real-time same-page toast and built-in rule migration belong to later minors.

## [1.1.1]

### Fixed
- Harden the Docker quickstart configuration and exclude local environment files from the image build context.
- Keep test-only gems out of the production Docker image.
- Add an isolated production-image startup and migration smoke test, including effective Compose configuration validation.

### Upgrade note
- Supply the existing deployment credentials before upgrading, review deliberate network access, and preserve persistent volumes. See the Docker section of the README for safe credential rotation guidance.

## [1.1.0]

### Changed
- Dispatch the 21 built-in achievements through committed domain events and ActiveJob, retaining the existing REST and plugin APIs.
- Preserve action-time recipients and eligibility, including repeated saves within a transaction; queue failures do not roll back Redmine operations.
- Improve responsive achievement cards and administration table scrolling, text contrast and keyboard access.
- Update release actions to Node 24 and scan published releases with CodeQL.

### Notes
- Uses the site's configured ActiveJob adapter. The transient queue is not a durable event log; an enqueue outage can miss an award.
- Existing synchronous achievement checks remain available for compatibility. Rules administration is unchanged.

## [1.0.0] - 2026-04-06

### Added
- Administration guide (`docs/ADMINISTRATION.md`)
- SemVer stability guarantee and security section in API documentation
- HTML sanitization on admin custom text inputs (defense-in-depth)

### Changed
- Public API surface now follows Semantic Versioning from this release forward

## [0.9.0] - 2026-04-05

### Added
- Composite DB index on `achievements(user_id, type)` for query performance
- Baseline accessibility: ARIA roles/labels, screen-reader-only labels, color contrast (WCAG AA)
- Test coverage expanded to 306 specs (icon_name, helper, leaderboard edge cases)
- README rewrite and CHANGELOG.md
- Ruby 3.4 added to CI matrix

### Changed
- N+1 query fixes: cached AchievementSetting lookups, pre-loaded leaderboard associations
- Modern `validates` syntax replacing `validates_presence_of`
- `.exists?` replacing `.size > 0` for existence checks

## [0.8.0] - 2026-04-01

### Added
- Public plugin API (`PervokaAchievement::Api.register_achievement`, `.award`, `.increment_progress`)
- Event hook interface (`PervokaAchievement::Api.on(:achievement_unlocked)`)
- REST API endpoints: `GET /achievements.json`, `GET /achievements/:id.json`, `GET /achievements/leaderboard.json`
- API documentation (`docs/API.md`)
- ~20 new specs for API and REST endpoints

## [0.7.0] - 2026-03-15

### Added
- Achievement tier system (Bronze, Silver, Gold)
- Achievement progress tracking with `achievement_progresses` table
- In-app toast notifications on achievement unlock
- 10 new achievements: Night Owl, Early Bird, Long Haul, Priority Expert, Detailed Reporter, Paperwork, Time Keeper, Self Starter, Weekend Warrior, Multi-tracker
- `TimeEntryPatch` for time tracking hooks
- 2 new migrations (006, 007), ~50 new specs

### Fixed
- Docker setup (use official Redmine entrypoint)

## [0.6.0] - 2026-03-01

### Added
- Achievement points system (10-25 pts per achievement)
- Admin-configurable custom point values
- Shareable personal achievement pages (opt-in public profiles)
- Simple leaderboard view ranked by total score
- Achievement tags system (milestone, exploratory, fun, skill, teamwork)
- 2 new migrations (004, 005), ~30 new specs

## [0.5.0] - 2026-02-15

### Added
- Achievement progress tracking (`achievement_progresses` table)
- Achievement tier support (Bronze / Silver / Gold)
- Progress bars in achievement list view

## [0.4.0] - 2026-02-01

### Added
- Admin panel at `/admin/achievements`
- Enable/disable individual achievements
- Override title, description, and quote per achievement
- `achievement_settings` table

## [0.3.0] - 2026-01-15

### Added
- 7 new achievements: CreateFirstIssue, ResolveFirstIssue, BugHunter, SpeedRunner, FirstComment, WikiEditor, TeamPlayer
- Achievement category system (issue, project, wiki, social, general)
- Categorized achievement list UI
- 3 new patches: JournalPatch, WikiContentPatch, MemberPatch
- Japanese and Simplified Chinese translations
- ~105 total specs

## [0.2.0] - 2026-01-01

### Changed
- Redmine 5.1 / 6.1 compatibility
- Rails 6.x / 7.x compatibility
- Ruby 3.1 / 3.2 / 3.3 support
- Zeitwerk autoloading
- Migrated from `include` to `prepend` patch pattern
- Migrated test suite to RSpec (65 specs)

### Fixed
- 6 critical bugs (typos, deprecated APIs, broken patches)

### Added
- GitHub Actions CI/CD
- Docker support
