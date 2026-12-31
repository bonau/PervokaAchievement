# Built-in achievements

The 21 built-in achievements are immutable data shipped with the plugin, in
[one manifest](../config/builtin_achievement_rules.json). Each entry holds its category, tier,
points, tags, event and condition. Built-in and custom rules share the closed, typed JSON
expression interpreter and the committed-event ActiveJob. Since v2.0 no Ruby class stands behind
an achievement.

An entry has two names. Its `type`, such as `FirstLoveAchievement`, is the public identity: it is
stored in awards, settings and progress, and used by REST, locale keys and `achievement_key`. It
has not changed since v1.0. Its `key`, such as `builtin:first_love`, only names the rule here and
in the log. Administrators can change enablement, points and texts, not conditions.

A built-in is single-stage. The committed event supplies a recipient and bounded facts, and the
condition decides the match. A lock on the user's row serializes deliveries, and each rule runs in
its own savepoint. No event delivery can create a second award of the same type.

## Data mapping

| Rule | Award, setting and progress type | Event | Condition (schema 4 and 5) |
|---|---|---|---|
| `builtin:first_comment` | `FirstCommentAchievement` | `journal.created` | `{"field":"notes_present","op":"eq","value":true}` |
| `builtin:detailed_reporter` | `DetailedReporterAchievement` | `journal.created` | `{"all":[{"field":"notes_present","op":"eq","value":true},{"field":"notes_length","op":"gte","value":200}]}` |
| `builtin:attach_a_picture` | `AttachAPictureAchievement` | `attachment.saved` | `{"field":"image_in_project","op":"eq","value":true}` |
| `builtin:paperwork` | `PaperworkAchievement` | `attachment.saved` | `{"field":"paperwork_eligible","op":"eq","value":true}` |
| `builtin:time_tracker` | `TimeTrackerAchievement` | `time_entry.created` | `{"always":true}` |
| `builtin:wiki_editor` | `WikiEditorAchievement` | `wiki.updated` | `{"always":true}` |
| `builtin:first_love` | `FirstLoveAchievement` | `issue.assigned` | `{"always":true}` |
| `builtin:self_assigned` | `SelfAssignedAchievement` | `issue.self_assigned` | `{"always":true}` |
| `builtin:create_first_issue` | `CreateFirstIssueAchievement` | `issue.created` | `{"always":true}` |
| `builtin:bug_hunter` | `BugHunterAchievement` | `issue.created` | `{"field":"tracker_name_normalized","op":"eq","value":"bug"}` |
| `builtin:multi_tracker` | `MultiTrackerAchievement` | `issue.created` | `{"aggregate":"distinct_trackers_by_author","op":"gte","value":3}` |
| `builtin:resolve_first_issue` | `ResolveFirstIssueAchievement` | `issue.closed` | `{"always":true}` |
| `builtin:speed_runner` | `SpeedRunnerAchievement` | `issue.closed` | `{"field":"hours_since_created","op":"lt","value":24}` |
| `builtin:early_bird` | `EarlyBirdAchievement` | `issue.closed` | `{"field":"days_until_due","op":"gte","value":0}` |
| `builtin:long_haul` | `LongHaulAchievement` | `issue.closed` | `{"field":"hours_since_created","op":"gte","value":720}` |
| `builtin:priority_expert` | `PriorityExpertAchievement` | `issue.closed` | `{"field":"priority_expert","op":"eq","value":true}` |
| `builtin:night_owl` | `NightOwlAchievement` | `issue.saved` | `{"any":[{"field":"local_hour","op":"gte","value":22},{"field":"local_hour","op":"lt","value":5}]}` |
| `builtin:weekend_warrior` | `WeekendWarriorAchievement` | `issue.saved` | `{"any":[{"field":"local_weekday","op":"eq","value":0},{"field":"local_weekday","op":"eq","value":6}]}` |
| `builtin:close_project` | `CloseProjectAchievement` | `project.closed` | `{"always":true}` |
| `builtin:it_must_be_kidding` | `ItMustBeKiddingAchievement` | `project.reopened` | `{"always":true}` |
| `builtin:team_player` | `TeamPlayerAchievement` | `member.created` | `{"aggregate":"active_memberships","op":"gte","value":3}` |

Old v1.1 and schema 2 events use the optional `legacy_condition` in the manifest if
they do not carry the newer raw snapshot fields. These are closed JSON trees as well,
with the identical award identity. Some fixed capture facts
(e.g. has eligible attachment container or assigned issue) describe domain state;
the capture path does not decide an award. Existing boolean fields remain available
for v1.2 custom rules and legacy envelopes. Custom rules never evaluate an unversioned
v1.1 event. Unknown/malformed versioned packets are rejected, not interpreted as old ones.
Schema 4 records the event-time priority relative to the active configured default
(strictly above it); old priority flags used a different convention and are not
interpreted as the corrected criterion. Local calendar facts use Redmine's user
timezone and server-local fallback.

For the two built-in issue creation/assignment milestones, any qualifying event can
grant the missing award once, including after upgrading or re-enabling an award.
The strict first-event flags are only for custom rules; they reflect the first
observable event in retained history. Older packets lack reliable strict flags;
an unsuccessful observation is unknown and cannot match a condition that
references it. No subsequent event or synthetic backfill fabricates first history.

## Tracker names and locales

`Bug Hunter` compares the captured tracker name to `bug` after case normalization; it is not a locale-independent tracker ID. If your translated or customized tracker has a different name (for example, a localized Bug tracker), this built-in does not match. Use a custom rule with your actual tracker name if you prefer not to rename the tracker.

## Upgrades

Nothing is re-evaluated or backfilled by an upgrade. See the
[migration guide](V2_MIGRATION.md) for v2.0, and [CHANGELOG.md](../CHANGELOG.md) for the steps of
earlier versions.
