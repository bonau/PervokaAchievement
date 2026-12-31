# Documentation acceptance

The root [README](../../README.md) is the installation guide. This directory contains its repeatable acceptance test, not a second set of instructions.

The [README quickstart workflow](../../.github/workflows/docs-quickstart.yml) extracts its marked shell blocks verbatim and runs them on an empty GitHub-hosted runner using the actual published v2.0.2 Redmine 7.0 image. It validates the optional loopback port override, then changes the initial admin password, grants the Developer role, creates a non-admin user and project membership, creates an issue as that user, and confirms the award and leaderboard using Chromium. It separately prepares demonstration data in the same disposable database for screenshots. No production data or credentials are used; never run the gallery script against a real site.

## Gallery provenance

The current gallery consists of four **real browser captures** from [the released-image quickstart run 52940459411](https://github.com/bonau/PervokaAchievement/actions/runs/52940459411) at commit `46ab48574ab589afb0c6d5b1cf0aa1b19abd5850` ([original artifact](https://github.com/bonau/PervokaAchievement/actions/runs/52940459411/artifacts/18319982012)). The published product image is unchanged. This artifact has SHA-256 `3da902dcfa3d16c6863dd5ef976ec29f908af9eaf9b3f8a10c544371c794f2ba`. The artifact expires, so the four gallery PNGs are stored in the repository.

| File | Actual demo state |
| --- | --- |
| achievement-dashboard.png | Six historical synthetic awards, 85 points; excerpt cropped below all six visible awards |
| rule-progress.png | Actual custom-rule card, two of four receipts, 20 points; element capture |
| leaderboard-toast.png | Five fictional team members, actual new Voice Heard award toast; trimmed below leaderboard |
| rule-editor.png | Unenabled editable Thoughtful Collaborator draft, title, points, target and add/remove conditions; full page |

The synthetic historical awards and progress are seeded **only after** the unscripted application flow has passed. The leaderboard toast is an actual committed-award delivery; the ranking reflects the page before that new notification and updates on reload. Captures are not retouched or generated mockups. The CI also preserves the initial genuine first-award and leaderboard screenshots as separate evidence.

The first gallery used Redmine 6.1 E2E images. Those remain in Git history; the curated gallery now matches the stable Docker quickstart's Redmine 7.0 UI.
