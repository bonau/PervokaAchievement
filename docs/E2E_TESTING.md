# Browser acceptance tests

This is a maintainer-only guide, not an installation guide. Use the [README](../README.md) for users.

The isolated browser suite uses a Redmine 6.1 test image, PostgreSQL and Selenium Chrome. It loads default data and synthetic fixtures, then checks the award flow, ordinary role permissions, progress, privacy, custom rules, settings and notifications at desktop and narrow widths.

From the repository root, with Docker Compose v2 available:

```bash
cd e2e
E2E_VIEWPORT=desktop docker compose up --build --abort-on-container-exit --exit-code-from test
mkdir -p artifacts
docker compose cp test:/app/screenshots/. artifacts/
docker compose down --volumes
```

Repeat with `E2E_VIEWPORT=narrow` if needed, saving screenshots separately. These are disposable test containers only. Never connect them to production data or mail, or use this volume-removal command on a real installation. See the [browser workflow](../.github/workflows/browser-acceptance.yml) for its exact CI invocation.

[Historical architecture notes](archive/E2E_TESTING.md).
