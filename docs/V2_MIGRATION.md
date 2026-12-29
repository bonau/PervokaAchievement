# Preparing plugin integrations for v2.0 (v1.4)

v1.4 **does not remove** legacy signatures, subclasses, registration, explicit
awards/progress, REST identifiers, or stored awards. New conditions should use the
closed JSON rule engine. Before v2.0, inventory extension-owned achievements and
the places where the extension calls `check_conditions_for`, `Api.register_achievement`,
`Api.award` or `Api.increment_progress`. Back up and test in a disposable upgraded
Redmine database; deploy web and workers together.

## Runnable migration today: a condition based on an existing event

Suppose a v1.x extension awards its first substantial comment by synchronously
calling `Api.award(:substantial_comment, user)` from a Journal patch. Instead,
in **Administration → Achievement Settings → Custom achievements**, create a
disabled draft using the existing event catalog:

- event: `journal.created` (recipient: the author)
- tier/points: your existing display configuration
- condition: notes present AND length at least 200
- target: 1 (or a count of distinct committed matching events)

Exact JSON tree (accepted by the existing v1.2–v1.4 interpreter):

```json
{"all":[{"field":"notes_present","op":"eq","value":true},{"field":"notes_length","op":"gte","value":200}]}
```

Verify the rule with synthetic comments in an isolated instance, disable the
legacy issuer and enable the new rule only at a coordinated cutover. Do not create
a second enabled identity in a production database where the same achievement
has already been awarded: the admin custom rule has a distinct `CustomRule:<id>`
identity. If preserving an existing external class identity, retain the v1.x
registration until the v2.0 identity migration is available. Do not delete or
relabel historical awards.

## Planned class-free v2.0 contract

The following is a **proposed v2.0 replacement contract**, not a callable API in
v1.4. Review it as part of the major release before deploying code that depends on
it.

| 1.x integration | v2.0 replacement design |
|---|---|
| `class MyAchievement < Achievement` plus patch invoking conditions | Code-owned rule definition with stable namespaced key; closed typed conditions on a committed event. |
| `Api.register_achievement(:first_merge_request, ...)` (returns a dynamic class) | Register a data definition by plugin namespace + stable key, event, AST, display metadata and target. Return a definition/identity, not a Ruby class. |
| `Api.award` / `increment_progress` used as a synchronous condition path | Emit a catalog-defined committed event with bounded typed facts and unique event ID. The rule engine evaluates and applies award/progress with the same idempotency guarantees as built-ins. |
| `Api.on(:achievement_unlocked)` | Retain the committed subscriber event and expose the class-free definition/identity; do not require matching a class. |
| REST `type`, `name`, award ID | Preserve legacy type/name and award IDs through the explicit definition map. |

A plugin-specific event (e.g. `my_plugin.merge_request.completed`) needs a
trusted, code-owned catalog entry with recipient, declared scalar types and
bounded fields. The producer publishes only after actual commit; no executable
condition, arbitrary field chain, SQL text or callback is accepted from an
administrator. The same RuleExpression evaluates all conditions. Repeated
delivery of the same event must not inflate progress. This capability is a
v2.0 interface requirement, not an invitation to use internal v1.4 model hooks
as a public event API.

### Existing external identity migration acceptance

For each stable namespaced key, map the existing generated STI type to the new
data definition before removing its subclass. Validate uniqueness and collision
handling, keep existing award IDs, timestamps, points/settings/progress and
`notified_at` values, and preserve known REST types. A missing extension remains
readable as an archived unknown definition. Do not infer missing historical
metadata or change scores retrospectively. Test a real previous-release backup,
mixed old event packets, external API handoff, disabled rule, concurrent replay
and all known recipients through the new engine. Existing historical duplicate
awards require an explicit policy and must not be silently deleted.
