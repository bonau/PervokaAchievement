# Custom achievements (v1.2+)

Open **Administration → Achievement Settings → Custom achievements → New custom achievement**.
Create a draft, choose the event and use the nested condition editor. Set title, description,
quote, category, tier and points; optionally require multiple distinct matching events.
Enable the rule when ready. New awards use the existing achievement dashboard, profile,
score, mail and same-page toast (with a page-load fallback). The rule editor is administration-only.

## Examples and event semantics

- **First substantial comment**: `journal.created`, compare `notes_present = true` AND
  `notes_length ≥ 200`. Subject/notes content is not retained; only presence and length.
- **Multiple trackers**: `issue.created`, named aggregate `distinct_trackers_by_author ≥ 3`.
  This is the author's actual distinct tracker count captured at action time, not a live query.
- **Fast bug resolution**: `issue.closed`, `tracker_name = Bug` AND
  `hours_since_created < 24`. Case-sensitive string comparison; numbers are not rounded.
- **Repeat a task**: choose a matching event and target 5. Count separate committed, matching
  events; the same delivery retried by ActiveJob counts once.

Each event defines the recipient. For issue creation it is the author; assignment is
the assignee; self-assignment, closure and issue saving use the request actor.
Issue saved is now emitted on committed daytime saves as well. Each actual save counts,
not each unique issue. Member creation credits the user added to the project and captures
their active membership count. Journal creation credits the comment author, time entry
creation the time-entry owner, and wiki update the content author. Project transitions use
the request actor. The attachment event is specifically limited to eligible image or
paperwork saves after the attachment has a real container/project. See the code-defined
`PervokaAchievement::RuleCatalog` for the authoritative per-event field/aggregate list.
Nothing from issue descriptions, comment text, wiki content, file names or arbitrary record
methods is available as a rule field.

## Rule language and limits

Rules store one event, a target (1–1000), and one JSON tree. The editor writes the tree;
there is no Ruby, SQL, scripting or ad hoc method dispatch. Examples of exact nodes:

```json
{"all":[{"field":"tracker_name","op":"eq","value":"Bug"},{"field":"hours_since_created","op":"lt","value":24}]}
```

```json
{"aggregate":"distinct_trackers_by_author","op":"gte","value":3}
```

`always: true` matches every packet of the selected event; `all`, `any`, `not` nest typed
conditions. Comparisons use `eq/ne` for text/booleans and `eq/ne/lt/lte/gt/gte` for numbers.
All referenced facts must be present with valid types before boolean evaluation (including
under NOT or OR). Unknown events, fields, operators and extra keys are rejected. The
maximum encoded tree is 16 KiB, 64 nodes, six levels and 16 children/group. Evaluation
is structurally bounded and does not reject valid conditions just because a process pauses.
There are up to 500 definitions and 100 active rules per event. If existing data or
concurrent changes exceed that limit, the worker evaluates the first 100 in ID order;
the administration page displays the affected events and counts. Disable excess rules.

## Enablement, retry and migration

- A rule initially saves disabled unless explicitly enabled. First enablement seals its
  event, condition and target. Editable presentation fields remain compatible with the
  existing dynamic points semantics. Create a separate rule if conditions must change.
- Only events captured at or after the latest enablement can qualify. A rule disabled
  before a worker evaluates does not consume that event, even if it was queued earlier.
  Re-enabling does not replay events from the disabled interval. Prior earned awards and
  accrued progress are retained. Nonmatching rules do not take a rule-row lock. Matching
  rules are checked again under the lock to serialize awards against administrative changes.
  Locked or otherwise inactive accounts do not receive new built-in, custom or plugin awards.
- An award is uniquely identified by (user, custom rule), separate from the built-in and
  plugin types. For targets greater than one, receipt identifiers (rule, user, event UUID) are
  stored transactionally only until the target is reached. No event payload or durable
  event history is stored. Receipt and award commit together. A failed rule is logged with
  its ID and exception class, without payload, and does not roll back the source action.
- Rules are not retroactive. An old v1.1 queued packet still receives the existing built-in
  seed-rule evaluation, but lacks the schema version and event UUID required by custom rules. Configure
  a durable ActiveJob adapter for production; enqueue outages can miss awards as in v1.1.
- REST continues to expose existing keys for all other awards. Custom awards use stable
  `type: "CustomRule:<id>"` and `name: "custom_rule_<id>"` plus the custom display text,
  not internal rule expressions. Subscribers to `achievement_unlocked` receive the rule as
  `achievement_definition`.
- No condition creates a Ruby class. Since v2.0 the rule engine is the only way to award; see the
  [migration guide](V2_MIGRATION.md) for plugins that used the 1.x interface.

Back up the database and apply the ordinary plugin migration before deploying v1.2 or later. Stop
and drain workers during a coordinated upgrade. Do not downgrade by dropping the new tables
if custom rules or awards are in use; that is data loss. Disabling a rule hides future
locked entries while leaving previously unlocked history visible.

## Built-in achievements

v1.3 ships a versioned, code-owned [JSON seed manifest](../config/builtin_achievement_rules.json)
for all 21 built-ins, evaluated by the same RuleExpression interpreter. The seed IDs map
explicitly and one-to-one to the types stored since v1.0 (and the same setting/progress keys); no
duplicated custom-rule row or numeric ID is allocated. Existing REST types, names, history
and points are unchanged. The v1.1 unversioned and v1.2 schema 2 packets select the legacy
JSON expression where necessary. Schema 3 packets use the raw typed snapshot comparisons
and retain the old boolean fields because they are part of the v1.2 custom-rule catalog.
The existing custom rules still accept valid schema 2 packets. Schema 4 (v1.3.1+)
records the corrected event-time priority and Redmine local calendar values. The
custom `first_issue` and `first_love` flags now mean the first observable event
in retained issue/journal history, not every creation/assignment. The flags can
be unknown if an observation failed; any rule referencing an unknown/missing
flag fails closed, including NOT and OR. Older schema 2/3 first flags are not
trusted, and older priority flags are not interpreted as the new criterion.
The built-in milestone awards still allow a later qualifying event to award a
missing milestone once. v1.4 retains schema 4.

See [Built-in achievements](BUILTIN_RULES.md) for the mapping and supported packet versions.

### Schema 5 (v1.6)

The source transaction reads retained issue/journal history and captures a candidate, without
writing a first-occurrence marker. After commit, the worker serializes observations using the
same actor lock as awards. The marker records a claimed event ID and the earliest known
non-first time at microsecond precision. A later-delivered candidate can count if it occurred
strictly before the known non-first time and nobody claimed the first. Replays of the claimed
event keep their original result; two concurrent eligible candidates compete for one claim.
An unknown observation stays unknown. Old markers are authoritative and schema 4 and earlier
packets retain their old interpretation; the worker does not re-read historical facts.

This is the first observable event, not a guarantee of the earliest event in wall-clock
order across concurrent or delayed transactions. A lost queue message can lose the observation;
deleted or unrecorded records cannot be recovered. Stop web producers and workers, back up,
drain pending work and deploy them together. A v1.5 worker cannot interpret schema 5.
