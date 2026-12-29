# Built-in rule seeds (v1.3)

Built-ins and custom rules share the closed, typed JSON expression interpreter and
the committed-event ActiveJob. Built-in seeds are immutable, versioned application
data in [the manifest](../config/builtin_achievement_rules.json), not admin-writable
records. Unlike custom definitions, they **project to the old award type**. This makes
v1.3 a schema-neutral transition: no bulk rewrite, ID reassignment, synthetic new award,
or duplicate custom-rule row. Existing localized titles, tags, icons, tiers, settings,
point overrides, earned dates, delivery state and progress stay exactly where they were.
Administrators can still change existing enablement and presentation settings.

A seed is single-stage. The committed event supplies a recipient and bounded facts;
the same RuleExpression validation and evaluation used by custom rules decides the
match. The user row lock serializes event deliveries and explicit 1.x builtin awards.
Each seed is evaluated independently in a savepoint. No worker dispatches to an
achievement subclass's condition method. The STI record remains only the 1.x award and
presentation projection. Explicit synchronous checks remain deprecated but compatible;
v2.0 removes that route after the v1.4 migration preparation.

## Data mapping

| Stable seed | Existing award / setting / progress type | Event | Condition (schema 4) |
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
with the identical seed and award identity. The new snapshot comparisons avoid
putting condition thresholds into the achievement subclass. Some fixed capture facts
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

## Coordinated upgrade

1. Back up the Redmine database and application assets.
2. Stop and drain old workers. Deploy all web and worker processes together. An old
   v1.2 worker does not accept schema 3 custom events; don't mix producer/consumer versions.
3. Apply normal plugin migrations (v1.3.0 is schema-neutral; v1.3.1 adds the
   first-observation table and configurable view permission migration) and restart Redmine/workers. Queued old packets are supported by the new worker.
4. Inspect existing locked/unlocked states and scores, then exercise a new committed
   issue/comment. Repeating a delivery or explicitly checking the same built-in
   cannot create a second award via the supported award paths.

The transition is not a backfill or event store. Old history is not re-evaluated,
and queue delivery semantics are unchanged. Existing custom rule receipts retain
their IDs and enablement cutoffs. v2.0 can replace the STI presentation projection with
a data definition using the same identity map rather than rewrite historical identifiers.
