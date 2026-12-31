> **Historical record — obsolete.** This describes an earlier version and is not a current setup or verification guide. See the [current README](../../README.md).

## Browser acceptance — achievement dashboard layout

Verified commit `77cd357519b2ecb6c3446acf0c701bf1fd2f5398` · [Browser acceptance run 52046207902](https://github.com/bonau/PervokaAchievement/actions/runs/52046207902) · [Compatibility CI](https://github.com/bonau/PervokaAchievement/actions/runs/52046207871).

Actual, unmodified screenshots from isolated Redmine 6.1 Chrome with synthetic test data, visually reviewed in the Dot VM. Redmine ran in GitHub Actions. Images are stored separately on `dot/ui-evidence`.

### Desktop
![Desktop achievement dashboard](https://raw.githubusercontent.com/bonau/PervokaAchievement/51bc7bf26550cdaa75d3be293f4165f4a79633f8/ui-evidence/pr-96/77cd357/desktop.png)

### Narrow (390 px)
![390px achievement dashboard](https://raw.githubusercontent.com/bonau/PervokaAchievement/51bc7bf26550cdaa75d3be293f4165f4a79633f8/ui-evidence/pr-96/77cd357/narrow.png)

Unlock dates appear below the titles. Minimum text column: desktop 280.8 px, narrow 256.8 px. No page-level horizontal overflow; minimum measured text contrast 4.83:1. Both browser scenarios and all five compatibility rows passed.

[Original desktop artifact](https://github.com/bonau/PervokaAchievement/actions/runs/52046207902/artifacts/17950840910) · [Original narrow artifact](https://github.com/bonau/PervokaAchievement/actions/runs/52046207902/artifacts/17949394781).

This record documents the browser-tested commit above; later implementation changes require new evidence. PR remains draft; no minor release yet.
