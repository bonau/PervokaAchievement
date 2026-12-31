# Known limits

What v2.0 does not guarantee, and what you can do about it.

## Delivery of events

| Limit | What you can do |
|-------|-----------------|
| Redmine's default Active Job adapter keeps jobs in memory. A restart loses the events that wait there. | Use a persistent adapter with a running worker. |
| When the queue refuses a job after a save, the save stays and the event is logged as failed. It is not sent again. | Watch the log for `enqueue failed` and `enqueue unsuccessful`. |
| Deadlocks, lock timeouts and lost connections are tried five times in total. After that the job fails, and your adapter decides what happens to it. | Monitor failed jobs of your adapter. |
| Awards are not given for the past. An event that was lost or happened before a rule was enabled does not count later. | None. |
| "First issue" and "first assignment" mean the first one in the history that still exists. | None. |

## Notifications

A message on the page can appear twice when the browser closes before it confirms the first one.
Mail goes through the same queue as other jobs, so it may arrive later or, after a restart with the
default adapter, not at all. Subscribers of `achievement_unlocked` are not called again after a crash.

## Stored data

- Duplicate awards that an older version stored stay and count in the total. The plugin never deletes
  or merges them by itself.
- Awards of a removed plugin stay readable. They have no points unless a point override is stored.
- When a user is deleted, the rows of this plugin for that user can stay in the database. No
  profile and no leaderboard shows them, and the plugin does not delete them: back up and decide
  for yourself.
- On MySQL, an old progress row or event receipt whose type differs only in letter case blocks the
  correct type for that user. It is reported as `identity_conflict`, nothing is counted and the old
  row is never changed. Back up, and first make sure that the old row really belongs to the same
  achievement. Only then correct its `achievement_type`. A row of another achievement must keep its
  type.

## Size

- The leaderboard shows every visible user with an award on one page.
- For each event, at most 100 enabled custom rules are evaluated.
- One custom rule is checked again under a row lock when it matches. Users who match the same rule at
  the same moment wait for each other for a short time. A shared lock would be slightly faster, but on
  PostgreSQL it can keep an administrator from disabling a busy rule.

## Privacy

The leaderboard shows the name, score and number of awards of every user that the viewer may see in
Redmine, also when the detailed profile is private. Remove the `view_achievements` permission to
hide it.

## Docker image

The image contains the official Redmine image. Weaknesses in its packages are fixed by a new Redmine
image, not by this plugin. Rebuild regularly and scan the result.
