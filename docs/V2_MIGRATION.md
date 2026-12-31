# Upgrading to v2.0

v2.0 removes the 1.x way of adding achievements with Ruby classes and direct awards. All
conditions now go through the closed JSON rule engine. Stored awards, dates, settings,
points, progress, notification state and REST identifiers stay as they are. There is no new
database migration, and no row is rewritten.

You are affected if you maintain or use **another plugin or a patch** that adds achievements
to this one. If you only use the 21 built-in achievements and the rules from the
administration pages, follow [Upgrade steps](#upgrade-steps) and skip the rest.

## Upgrade steps

1. While still on v1.6, look for plugins that use the old interface (from the Redmine root):

   ```sh
   bundle exec rake pervoka_achievement:legacy_inventory
   ```

   The scan is read-only and lists paths, lines and interface names. Dynamic calls,
   unusual formatting (a comment between `<` and `Achievement`) and files reported as
   `not scanned` need a manual look. Migrate or disable every plugin that really uses one.
2. Back up the database and test the upgrade with a copy.
3. Stop web and worker processes that create new work. Let the **mail queue finish on the old
   version**. A notification mail queued before v1.6 refers to a Ruby class that v2.0 does not
   have, and cannot be delivered afterwards. Do not delete these jobs. Finishing them also
   works on v1.6 as a step in between.
4. Install v2.0, run `redmine:plugins:migrate` (needed when you come from v1.5 or earlier, or
   when a migrated plugin adopts a type) and start web and worker processes together.

Event packets that are still in the queue are understood: v2.0 reads the packets of every
version since v1.1 and writes the same schema 5 as v1.6.

### Going back to v1.6.0

Stop and drain v2.0, install v1.6.0 and start it again. No downgrade migration is needed.
v1.6.0 reads awards, progress, settings, notices and queued packets that v2.0 created. Plugins
that you migrated for v2.0 work in v1.6.0 too. Older versions need the steps in their own
release notes.

## What was removed

| 1.x | In v2.0 | Replacement |
|---|---|---|
| `class MyAchievement < Achievement` | Fails when Redmine starts, and names this guide | `Api.define_event` and `Api.define_achievement`, then `Api.emit` where the patch was |
| `Api.register_achievement(:key, ...)` | Fails when Redmine starts, and names this guide | `Api.define_achievement('plugin:key', ...)` |
| `Api.award(:key, user)`, `user.award(...)` | Award nothing and return `nil` | `Api.emit` with the condition `{"always":true}` |
| `Api.increment_progress(:key, user, increment: n)` | Counts nothing and returns `nil` | `target_count` with `increment_field`, for positive increments |
| `Api.registered?`, `Api.registered_keys` | Return `false` and `[]` | `Api.definition('plugin:key')` |
| `payload[:achievement_class]` | Not in the payload | `payload[:achievement_key]` or `payload[:achievement_definition]` |
| The 21 classes such as `FirstLoveAchievement` | `NameError` | The type as a string: `user.awarded?('FirstLoveAchievement')` |
| `check_conditions_for`, `increment_progress_for`, `check_achievement`, `Achievement.registered_achievements` | `NoMethodError` | None needed; conditions run in the background job |

Starting fails on purpose for the first two: a plugin that silently stopped awarding would be
harder to notice. The calls in the next three rows can run while a user saves an issue, so they
never raise. The first call of each is written to the log as
`PervokaAchievement legacy_call <name> removed_in_v2`. Search for `legacy_call` after the upgrade.

A plugin that names a removed class or method directly does fail at that point. This is why the
inventory comes first.

An award now needs exactly one identity: a type that is defined, or a custom rule. Creating one
without a type, with an unknown type or with other letter case is refused.

## Moving a condition on an existing event

Suppose a v1.x extension awards its first substantial comment by synchronously
calling `Api.award(:substantial_comment, user)` from a Journal patch. Instead,
in **Administration → Achievement Settings → Custom achievements**, create a
disabled draft using the existing event catalog:

- event: `journal.created` (recipient: the author)
- tier/points: your existing display configuration
- condition: notes present AND length at least 200
- target: 1 (or a count of distinct committed matching events)

Exact JSON tree (accepted since v1.2):

```json
{"all":[{"field":"notes_present","op":"eq","value":true},{"field":"notes_length","op":"gte","value":200}]}
```

Verify the rule with synthetic comments in an isolated instance, disable the
legacy issuer and enable the new rule only at a coordinated cutover. Do not create
a second enabled identity in a production database where the same achievement
has already been awarded: the admin custom rule has a distinct `CustomRule:<id>`
identity. If preserving an existing external class identity, use
a definition with `replaces` instead, as described below. Do not delete or
relabel historical awards.

## Moving an achievement of your plugin

This works in v1.5, v1.6 and v2.0, so you can migrate and release your plugin before anyone
upgrades. [API.md](API.md#defining-achievements) lists every option.

Suppose your 1.x plugin uses `register_achievement(:code_reviewer, target_count: 1000, points: 15)`.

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

Until step 3 has run, existing awards are readable as archived awards without their points, and
nothing new is awarded (`identity_unbound`). **Administration → Achievement Settings** lists
this state. A claimed type can never move to another key, also after your plugin is removed. An
event that was in the queue before the type was claimed is not counted later.

Awards are asynchronous. To act on one, subscribe to `achievement_unlocked` and compare
`achievement_key`. Negative corrections and reversals have no replacement; describe your case in
an issue if you depend on them.

Test with a real backup: existing award IDs, dates, settings, points, progress and notification
state, the REST output, a disabled achievement, repeated events and queued packets. Do not
delete historical duplicate awards silently.

Going back to v1.4 (`redmine:plugins:migrate NAME=pervoka_achievement VERSION=12`) deletes the
ownership records. After the next upgrade, Redmine still regards your adopting migration as
done, so run it again: migrate your plugin down to the version before it
(`NAME=my_plugin VERSION=<previous>`), then run `redmine:plugins:migrate`.

## Awards that nothing defines

Awards of a removed or unmigrated plugin, and old rows without a type, stay in the database and
on the profile. **Administration → Achievement Settings** lists their types and numbers. They
score as in v1.6: nothing without a stored point override, and 10 points for a row without a type.
