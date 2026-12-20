# Release checks

1. Before tagging a minor or patch, confirm the Redmine compatibility matrix passes
   and run the browser acceptance flow with synthetic data. Review the dashboard,
   leaderboard, admin pages and toast at desktop and narrow widths. Background
   awards can appear on a subsequent request; verify the eventual award and that
   refreshing does not repeat it. A failed or skipped run is not approval.
2. After a stable GitHub Release is published, check CodeQL for the exact tag and
   review the dependency advisories and changed authorization, data access and
   input validation. The tag-driven publishing workflow calls CodeQL directly
   because releases created with its GITHUB_TOKEN do not start a second workflow.
   Manually published stable releases also trigger CodeQL. An analysis job passing
   means that analysis ran, not necessarily that there are no alerts.
3. Handle confirmed security findings privately. Fix on a branch based on the
   affected release line, add defensive regression tests, and verify CI, the
   relevant browser checks and the security scan before publishing the next
   unused patch version. Do not publish a no-op patch or retag an existing release.

For local browser testing, use the isolated setup in [E2E_TESTING.md](E2E_TESTING.md).
Never connect the acceptance environment to a production database or mail service.
