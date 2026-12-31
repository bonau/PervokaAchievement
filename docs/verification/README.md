# Documentation acceptance

The root [README](../../README.md) is the installation guide. This directory contains only its repeatable acceptance test, not a second set of instructions.

The [README quickstart workflow](../../.github/workflows/docs-quickstart.yml) extracts its four marked shell blocks verbatim and runs them on an empty GitHub-hosted runner. It then uses an actual browser to change the initial admin password, grant the default Developer role, create a non-admin user and project membership, create an issue as that user, and confirm the award and leaderboard. The run uses disposable data and the pinned released image, not a rebuilt development image. Never run it against an existing Redmine.

The feature gallery in the README uses the original PNGs from [the v2.0.2 desktop browser acceptance artifact](https://github.com/bonau/PervokaAchievement/actions/runs/52929670111/artifacts/18314954065) (synthetic users and data, Redmine 6.1, source commit 061b74d4b3587b755ee0371a39c0a7d472a9c68a, identical Git tree to release 372c848). The artifact expires; the selected originals are kept here in the repository:

| Gallery file | Original artifact filename |
| --- | --- |
| achievement-dashboard.png | 12_attachment_awards.png |
| rule-progress.png | 21_custom_rule_progress.png |
| rule-editor.png | 20_custom_rule_reopened.png |
| leaderboard-toast.png | 26_live_notification_same_page.png |

Archive SHA-256: `ddd71d4d22c8d52cb9ebb45bc7911935dc2a38cf15a4022b9fd8202aa9b712ae`.

The gallery depicts additional scripted test actions, not the initial installation state.
