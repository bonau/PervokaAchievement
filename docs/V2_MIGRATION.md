# Preparing plugin integrations for v2.0

v1.5 **does not remove** legacy signatures, subclasses, registration, explicit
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
identity. If preserving an existing external class identity, use
a class-free definition with `replaces` instead, as described below. Do not delete or
relabel historical awards.

## Class-free definitions, available since v1.5

v1.5 runs the new interface beside the unchanged 1.x interface, so a plugin can move before
v2.0 removes the old one. [API.md](API.md#class-free-definitions-v15) lists every option.

| 1.x integration | Replacement in v1.5 and v2.0 |
|---|---|
| `class MyAchievement < Achievement` plus a patch invoking conditions | `Api.define_event` and `Api.define_achievement`, then `Api.emit` where the patch was. |
| `Api.register_achievement(:key, ...)` (returns a class) | `Api.define_achievement('plugin:key', ...)` (returns a frozen descriptor). |
| `Api.award(:key, user)` (returns the award) | `Api.emit` with the condition `{"always":true}`. Awards are asynchronous: to act on one, subscribe to `achievement_unlocked` and compare `achievement_key`. |
| `Api.increment_progress(:key, user, increment: n)` | `target_count` with `increment_field`, for positive increments. |
| `Api.registered?`, `Api.registered_keys` | `Api.definition('plugin:key')`. |
| Comparing `payload[:achievement_class]` | Comparing `payload[:achievement_key]`. |

Negative corrections and reversals have no replacement yet. Describe your case in an issue
before v2.0 if you depend on them.

### Moving an existing achievement

Suppose `register_achievement(:code_reviewer, target_count: 1000, points: 15)` is in use.

1. Remove the registration (or the subclass) and every `award`/`increment_progress` call.
2. Define the event and the achievement with the same options, and name the old type:

   ```ruby
   PervokaAchievement::Api.define_achievement 'my_plugin:code_reviewer',
     event: 'my_plugin.merge_request.completed', condition: { 'always' => true },
     target_count: 1000, increment_field: 'lines', points: 15,
     replaces: 'CodeReviewerAchievement'
   ```

3. Claim the old type in a migration of **your** plugin:

   ```ruby
   class AdoptCodeReviewer < ActiveRecord::Migration[6.1]
     def up
       PervokaAchievement::Api.adopt_type!('my_plugin:code_reviewer', 'CodeReviewerAchievement')
     end

     def down; end # ownership is permanent
   end
   ```

   Redmine migrates plugins in the order of their IDs. `adopt_type!` also works when your
   plugin comes before `pervoka_achievement`, on an upgrade and on a new installation. It is
   safe to repeat. A conflict raises `ArgumentError`, stops the migration and changes nothing.

4. Test with a copy of the database, then stop and drain the workers, run
   `redmine:plugins:migrate` and start web and worker processes together.

Existing awards, dates, settings, progress, notification state, locale keys and the REST
`type` and `name` stay as they are; no row is rewritten. A disabled achievement stays disabled.

Until step 3 has run, existing awards are readable as archived awards without their points,
and nothing new is awarded (`identity_unbound`). If the old class is still registered it keeps
handling the type (`legacy_class_present`). Both states are listed in **Administration →
Achievement Settings**. A claimed type can never move to another key, also after your plugin
is removed. An event that was still in the queue when you replaced the class is not counted
again, because the definition was not active when it happened.

Going back to v1.4 (`redmine:plugins:migrate NAME=pervoka_achievement VERSION=12`) deletes the
ownership records. After the next upgrade, Redmine still regards your adopting migration as
done, so run it again: migrate your plugin down to the version before it
(`NAME=my_plugin VERSION=<previous>`), then run `redmine:plugins:migrate`.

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

## Prepare in v1.6 before removing STI

From the Redmine root, run `bundle exec rake pervoka_achievement:legacy_inventory`
while still on v1.6. This read-only advisory scan lists plugin-relative paths,
line numbers, and legacy interface tokens, including the 21 built-in class
names, `check_achievement`, `registered_achievements`, `achievement_class`, common `Class.new(Achievement)` and multiline inheritance in Ruby/templates including Jbuilder. Dynamic calls and excluded
or oversized files require manual review. It does not execute plugin code or
automatically modify an integration. Resolve every finding that is an actual
legacy dependency before upgrading; test a copy of your installation.

v1.6 enqueues notification mail with a scalar achievement ID, and accepts the
old object argument so existing queued messages can still finish. Stop producers
and drain the mail queue **while on v1.6** before removing the achievement classes
in v2.0. An older GlobalID referencing a removed class cannot deserialize after
the upgrade. Coordinate web/worker shutdown and backup.

v1.6 emits schema 5. Drain old workers and deploy web/workers together; a v1.5 worker
does not process the new schema. To roll back, stop v1.6 producers and drain schema-5
work first. Old first-observation rows retain their IDs and tokens; rolling back
migration 015 removes only the new arbitration fields. Do not roll back database data
without a backup. Existing stored text is not rewritten by v1.6 display corrections.

For a direct v1.3.1, v1.4.0 or v1.5.0 → v2.0 upgrade, let legacy mail
jobs finish on the source release before removing classes (or use the v1.6
bridge and finish them there). Draining means delivering the jobs, not deleting
them. Versioned domain-event packets are a separate compatibility contract;
a successful stored-data downgrade does not guarantee recovery of in-flight
mail or a packet version the older worker cannot read.
