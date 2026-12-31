# Release checks

1. Before tagging a minor or patch, confirm the Redmine compatibility matrix passes
   and run the browser acceptance flow with synthetic data. Review the dashboard,
   leaderboard, admin pages and toast at desktop and narrow widths. Background
   awards can appear on a subsequent request; verify the eventual award and that
   refreshing does not repeat it. Browser tests also measure rendered card text,
   tier/tag labels, points and sharing hints against a 4.5:1
   ordinary-text contrast target (default theme at both viewport widths).
   The browser also checks unlock dates remain visible within the text column,
   card contents fit, and the dashboard has no horizontal page overflow. This
   is a scoped regression check, not a full accessibility audit. The browser suite also exercises custom-rule progress.
   A failed or skipped run is not approval.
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

### Queue durability

The first-comment browser test uses the in-process Async adapter. It verifies
that the award appears once while Redmine is running; it does not verify
delivery across crashes or restarts. Async keeps pending jobs in memory. Use
a persistent Active Job adapter with an active worker for restart protection
of jobs that have successfully entered the queue (see
[Rails Active Job](https://guides.rubyonrails.org/v7.2/active_job_basics.html#backends)).
An enqueue failure after the comment commits is logged, and the comment remains
saved. There is no event outbox or automatic replay for that gap. See [known limits](KNOWN_LIMITS.md).

For local browser testing, use the isolated setup in [E2E_TESTING.md](E2E_TESTING.md).
Never connect the acceptance environment to a production database or mail service.
