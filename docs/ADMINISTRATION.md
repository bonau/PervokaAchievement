# Administration Guide

This guide covers how to configure and manage PervokaAchievement as a Redmine administrator.

## Permissions

PervokaAchievement adds one permission that can be assigned to roles:

- **View achievements** (`view_achievements`) — allows users to see the achievement list, their profile, the leaderboard, and the profile hook on user pages.

Go to **Administration > Roles and permissions** and check **View achievements** for each role that should have access. The v1.3.1 migration preserves access for existing logged-in roles; admins can revoke it. For fresh installations, assign permission after loading default role data. Follow the [README walkthrough](../README.md#3-first-sign-in-and-role-permissions).

## Admin Panel

Navigate to **Administration > Achievement Settings** (`/admin/achievements`) to manage all registered achievements.

### Enable / Disable Achievements

Each achievement has a checkbox in the **Enabled** column. Uncheck it to prevent the achievement from being awarded. Disabled achievements are hidden from the user-facing achievement list.

### Customize Points

Enter a number in the **Points** column to override the default point value. Leave it blank to use the code-defined default (shown as placeholder text).

### Customize Text

You can override the **Title**, **Description**, and **Quote** for any achievement. These overrides take precedence over the locale defaults. Leave fields blank to use the default i18n text.

HTML tags are automatically stripped from custom text for security.

### Saving Changes

Click **Save** at the bottom of the page. All changes are applied at once.

## Custom achievements

From **Administration → Achievement Settings → Custom achievements** (`/admin/custom_achievements`), create a draft, choose the event, condition and required count, configure title, points and tier, then enable when ready. See the [custom rules guide](CUSTOM_RULES.md) for examples. Enabled rules seal their condition and target; create a new rule to change those fields.

## Achievement Categories

Achievements are organized into five categories:

| Category | Description |
|----------|-------------|
| Issue    | Creating, resolving, working with issues and time tracking |
| Project  | Closing or reopening projects |
| Wiki     | Editing wiki pages |
| Social   | Comments, attachments, team membership |
| General  | Non-image file uploads and other actions |

## Achievement Tiers

Each achievement has a tier reflecting its difficulty:

| Tier   | Typical criteria |
|--------|-----------------|
| Bronze | Simple one-time actions (e.g., create first issue) |
| Silver | Actions requiring effort or time (e.g., 10+ bug reports) |
| Gold   | Challenging or rare accomplishments (e.g., close an issue within 24h) |

## Achievement Tags

Tags provide a secondary classification:

- **milestone** — first-time accomplishments
- **exploratory** — trying new features
- **fun** — lighthearted achievements
- **skill** — demonstrating expertise
- **teamwork** — collaborative actions

## Leaderboard

The leaderboard at `/achievements/leaderboard` ranks active award holders visible to the viewer under Redmine's user visibility rules. It requires the `view_achievements` permission. A user's detailed-profile opt-in controls links to and access to their detailed achievements, not the rank, aggregate score, or count for a visible leaderboard entry. Unknown archived achievement points do not contribute to totals unless an explicit stored points override exists.

## User Profiles

Users can opt in to a public achievement profile at `/achievements/:user_id`. The toggle is on their own achievements page. Admins and users viewing themselves do not need public-profile opt-in. Other viewers must also be able to see the user under Redmine's user visibility rules, and the target must opt in.

## Notifications

When a user unlocks an achievement:

1. **Email** — a notification email is put in the job queue.
2. **Toast** — an already-open, visible Redmine page checks for its user's newly
   committed awards at a configurable interval (initially three seconds, backing off to 30 seconds after repeated empty responses) and displays an in-app popup
   (auto-dismisses after six seconds). A full page load also includes a fallback
   batch. No separate broker, WebSocket setup, OS or browser push service is
   required.

The browser claims a bounded batch for 30 seconds and acknowledges it only after
rendering. A second tab cannot claim the same active lease. If a response is
lost or a browser closes before acknowledgment, the unacknowledged award becomes
available after the lease expires; a subsequent active page or reload can recover
it. If a client displays a toast but closes before acknowledgment, a replay can
occur; this is recoverable delivery, not distributed exactly-once rendering.
Background tabs do not poll. Empty and failed requests back off to reduce load.
In **Administration > Plugins > Pervoka Achievement > Configure**, choose the initial
interval (3, 5, 10, 15, 30 or 60 seconds) or page-load-only mode. Disabling live
checks still permits page-load fallback and acknowledgment. Existing open pages
receive the new interval on their next successful check; disabling stops their
next live claim. Notifications require an existing valid session and respect
Redmine session lifetime and idle policy without counting notification checks as
interactive activity.
A user needs the `view_achievements` permission even for their own notifications.
Revocation stops future delivery. Historical `notified_at` values are retained.

Email and page-load notifications remain automatic. To prevent notifications for a specific achievement, disable the achievement in the admin panel.

See [known limits](KNOWN_LIMITS.md) for what delivery does not guarantee.

## REST API

When Redmine's REST API is enabled (**Administration > Settings > API > Enable REST web service**), the following JSON endpoints are available:

| Endpoint | Description |
|----------|-------------|
| `GET /achievements.json` | Current user's achievements |
| `GET /achievements/:id.json` | Specific user's achievements (respects visibility) |
| `GET /achievements/leaderboard.json` | Ranked leaderboard |

See [API.md](API.md) for full details.

## Plugin API

Other Redmine plugins can define achievements and subscribe to events. See [API.md](API.md) for the developer API reference.

The settings page also lists what is not active: definitions of other plugins that wait for a migration, and stored awards that nothing defines any more, for example after a plugin was removed. These awards stay on the profiles. They add no points unless a point override is stored for their type.

Types that differ only in letter case are different types. PostgreSQL can keep a setting for each. On MySQL there is room for one: when you change an achievement on this page and an old setting exists in another letter case, that setting takes the correct type and your values. An archived award in the old letter case then loses its custom points. Nothing changes while you leave the defaults.
