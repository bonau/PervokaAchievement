# PervokaAchievement API Documentation

## Stability Guarantee

This API follows [Semantic Versioning](https://semver.org/). v2.0 removed the 1.x class and
direct award interface; the [migration guide](V2_MIGRATION.md) lists every change. The REST API
and the interface below are the same as in v1.6.

- **Public API surface**: All REST endpoints and the `PervokaAchievement::Api` module documented below.
- **Patch releases** (2.0.x): Bug fixes only. No API changes.
- **Minor releases** (2.x.0): New endpoints or options may be added. Existing endpoints and method signatures remain backwards-compatible.
- **Major releases** (x.0.0): Breaking changes to endpoints or method signatures.

**What is NOT part of the public API** (may change without notice):
- Internal model methods and associations not documented here
- View partials and HTML structure
- CSS class names and DOM structure
- Database schema (use the documented API, not direct DB queries)

---

## REST API

All REST endpoints require Redmine API authentication (API key or HTTP Basic auth)
and `rest_api_enabled` to be turned on in Redmine administration settings.

Pass the API key as `key` query parameter or `X-Redmine-API-Key` header.

### GET /achievements.json

Returns the current user's achievement list (unlocked and locked).

**Response:**

```json
{
  "user": { "id": 1, "login": "admin", "name": "Admin User" },
  "total_score": 45,
  "unlocked": [
    {
      "id": 1,
      "type": "FirstLoveAchievement",
      "name": "first_love_achievement",
      "category": "issue",
      "tier": "bronze",
      "points": 10,
      "tags": [],
      "target_count": null,
      "unlocked_at": "2026-04-01T12:00:00Z"
    }
  ],
  "locked": [
    {
      "type": "SpeedRunnerAchievement",
      "name": "speed_runner_achievement",
      "category": "issue",
      "tier": "gold",
      "points": 25,
      "tags": ["fun", "skill"],
      "target_count": null,
      "progress": null
    }
  ]
}
```

For an archived historical achievement whose original definition is unavailable,
`points` may be `null` (unknown) unless a stored custom points override exists.
Unknown points are excluded from numeric totals; the historical award ID and
type are retained.

### GET /achievements/:user_id.json

Returns a specific user's achievements. Respects profile visibility settings
(public profile opt-in, or admin access).

### GET /achievements/leaderboard.json

Returns the achievement leaderboard, ranked by total score. Only active award
holders visible under Redmine's user visibility rules are included. The detailed
profile opt-in does not filter these aggregate rows; it still controls other
users' access to the detailed profile.

**Response:**

```json
{
  "leaderboard": [
    {
      "rank": 1,
      "user": { "id": 2, "login": "jsmith", "name": "John Smith" },
      "score": 75,
      "achievement_count": 5
    }
  ]
}
```

---

## Plugin API

The Plugin API allows other Redmine plugins to integrate with the achievement system
without modifying PervokaAchievement's source code. Achievements are data, never classes. See the
[migration guide](V2_MIGRATION.md) for moving an achievement of a 1.x plugin.

### Defining achievements

```ruby
# In your plugin's init.rb, after Redmine::Plugin.register:
PervokaAchievement::Api.define_event 'my_plugin.merge_request.completed',
  fields: { 'lines' => 'number', 'reviewed' => 'boolean' }

PervokaAchievement::Api.define_achievement 'my_plugin:code_reviewer',
  event:           'my_plugin.merge_request.completed',
  condition:       { 'field' => 'reviewed', 'op' => 'eq', 'value' => true },
  target_count:    1000,       # nil (default) awards on the first match
  increment_field: 'lines',    # optional; each match adds 1 without it
  category: :social, tier: :silver, points: 15, tags: [:teamwork]

# Where the event happens:
PervokaAchievement::Api.emit 'my_plugin.merge_request.completed',
  user: author, subject_id: merge_request.id,
  facts: { 'lines' => 120, 'reviewed' => true },
  dedup_key: "mr-#{merge_request.id}"   # optional
```

Definitions are data. They accept no block, class, SQL or method name. If a condition needs
Ruby, compute it first and send the result as a boolean fact. An achievement may use its own
plugin's events or a core event from [Custom rules](CUSTOM_RULES.md). Administrator rules
stay limited to core events.

This is a contract with trusted plugin code, not a permission sandbox. The installed plugin
ID in a name prevents collisions; it does not prove who called the method.

**Names.** An event is `<plugin id>.<subject>.<verb>` and an achievement key is
`<plugin id>:<name>`, up to 100 bytes of lowercase letters, digits and single underscores. A
key is permanent. Text comes from your plugin's locale files under
`achievement.my_plugin__code_reviewer` (`title`, `description`, `quote`).

**Errors.** An invalid definition raises `ArgumentError` at startup. Repeating an identical
definition returns the existing one; a different definition of the same name is an error. Both
define methods return a frozen descriptor. `Api.definition(key)` finds it later.

**What `emit` returns.** Ordinary validation and delivery failures return false without raising.
A transient database failure inside an open transaction is re-raised so its owner can roll back or retry the complete transaction. Never rescue that error merely to continue saving in the same transaction: InnoDB may already have rolled back all of it. After-commit diagnostic failures do not fail the already committed request.

- `true`: the event is valid and accepted for delivery after the outermost commit. Without an
  open transaction, it is already in the queue. It does not mean that an award was made.
- `false`: the event was rejected, or could not be queued at once.

Only transactions on Redmine's main database connection are observed. If your source record is
in another database, call `emit` after that database has committed. Delivery is best effort. It is neither
crash-proof nor exactly once.

"Outermost" means every transaction that is open, also one with `joinable: false`, where
`after_commit` of Rails would already run at the end of a nested transaction. If any
transaction around the call is rolled back, the event is dropped.

**Your tests.** Rails wraps a transactional test in such a transaction and never commits it.
Turn that off (`self.use_transactional_tests = false`), or let the wrapper not count, and put
`emit` in its own `transaction` block:

```ruby
# RSpec. Tests only: production code must never replace this.
before do
  wrapper = ActiveRecord::Base.connection.open_transactions
  allow(PervokaAchievement::TransactionParticipant)
    .to receive(:transaction_open?) { |connection| connection.open_transactions > wrapper }
end
```

**Facts** must contain exactly the declared fields: finite numbers (Integer or Float),
booleans, or strings up to 512 bytes. Integration code cannot emit a core event or set
`actor_id`, `subject_id`, `event_id`, `occurred_at`, `schema_version` or `plugin_definitions`.

An event can only award achievements that are defined, enabled and active both when it happens
and when the worker runs. An event from before an upgrade is therefore never counted later. Only
these two moments are checked: an achievement that was disabled in between, but is enabled again
when the worker runs, is still awarded.
Facts are stored in your job queue, but are not written to the application log.

**Repeats.** With a `dedup_key` (1 to 200 bytes of UTF-8, compared byte by byte), the same
event, user and key count once for each achievement. Send the same facts with the same key;
the system does not compare them. Without a key, every call is a new event. Progress only
grows: there is no correction or reversal.

**Diagnosis.** Subscribe to `event_rejected.pervoka_achievement` (rejection before acceptance) and
`event_failed.pervoka_achievement` (a problem after acceptance) with
`ActiveSupport::Notifications`. Subscribers run after the transaction that was open has ended, committed or not, so their own database work and errors cannot change it. The log line is written at once. See "Your tests" above for transactional tests. The payload and the log hold only `event_name`,
`achievement_key` and `reason`:

| Reason | Meaning |
|---|---|
| `unknown_event` | The event is not defined in this process |
| `invalid_user` | Not a saved, active, signed-in kind of user |
| `invalid_schema` | Facts or subject do not match the declaration |
| `payload_too_large` | Facts exceed 8 KB as JSON |
| `invalid_dedup_key` | Empty, too long or not UTF-8 |
| `enqueue_failed` | The queue did not accept the job |
| `delivery_failed` | The worker could not evaluate the achievement or store the result |
| `invalid_contribution` | `increment_field` was not an integer from 1 to 1,000,000 |
| `identity_unbound` | `replaces` is set but the type was not adopted |
| `identity_conflict` | MySQL only: progress or a receipt of a type that differs in letter case is in the way; nothing was counted or changed |

**Limits.** 32 fields per event; 50 events and 200 achievements per plugin; 50 plugin
achievements per event.

### Asking about awards

`user.awarded?(identity)` accepts a type (`'FirstLoveAchievement'`, `'my_plugin:code_reviewer'`),
a definition or a custom rule.

---

## Event Hooks

Subscribe to achievement system events:

```ruby
PervokaAchievement::Api.on(:achievement_unlocked) do |payload|
  # payload keys:
  #   :user                   - the User who unlocked the achievement
  #   :achievement            - the Achievement record
  #   :achievement_key        - stable identity: definition key, built-in type or CustomRule:<id>
  #   :achievement_definition - name, category, tier, points and tags as data

  Rails.logger.info "#{payload[:user].login} unlocked #{payload[:achievement_key]}"
end
```

**Supported events:**

| Event | Fired when | Payload keys |
|-------|-----------|-------------|
| `:achievement_unlocked` | Any achievement is awarded | `user`, `achievement`, `achievement_key`, `achievement_definition` |

Events are emitted after the outermost transaction around the award commits, and never if it is rolled back. Subscriber failures are caught and logged; they do not roll back the already committed award. Delivery is best-effort, not a durable exactly-once event stream.

---

## Authentication & Security

### REST API Authentication

All REST endpoints require one of:

- **API key** as `key` query parameter: `GET /achievements.json?key=YOUR_API_KEY`
- **API key** as HTTP header: `X-Redmine-API-Key: YOUR_API_KEY`
- **HTTP Basic auth** with Redmine credentials

The REST API must be enabled in Redmine: **Administration > Settings > API > Enable REST web service**.

### Profile Visibility

The `GET /achievements/:user_id.json` endpoint respects user privacy settings:

- Returns `404 Not Found` if the target user is not visible under Redmine user visibility
- Returns `403 Forbidden` if the visible target user has not enabled their public profile
- Admins bypass this restriction and can view any user's achievements
- Users can always view their own achievements

### Permissions

All achievement endpoints (both HTML and JSON) require the `view_achievements` permission assigned to the user's role in at least one project.

### Browser notification transport (internal)

The v1.4 claims/acknowledgments are private browser-session POST actions guarded by
CSRF, `view_achievements`, and current user identity; they are not additional public
REST endpoints and do not accept API-key impersonation or a target user. They
require a valid existing session without extending its idle deadline or writing the session cookie. Integration
plugins should continue subscribing to committed `achievement_unlocked` events,
not call internal notification routes.
