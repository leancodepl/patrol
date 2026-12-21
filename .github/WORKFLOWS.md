# GitHub Workflows Documentation

This document describes all GitHub Actions workflows used in the Patrol project. Each workflow is listed with its purpose, trigger conditions, and Flutter/Dart versions.

## Testing Workflows

### Android Testing

| Workflow name | Triggered | Device name | API level | Flutter version | Tags | Description |
|--------------|-----------|-------------|-----------|----------------|------|-------------|
| [test android device][test-android-device] | Weekly Mon 06:00 UTC | Pixel 8 (shiba) | 35 | Flutter 3.50.x (stable) | `android && physical_device` | Runs E2E tests on a Developer Device Platform physical device. Excludes `native_tests/` to reduce test duration. |
| [test android emulator][test-android-emulator] | PR, every 12h | Pixel7 | 36, 35, 34, 33, 32 | Flutter 3.50.x (stable) | `android && emulator` | Runs E2E tests on emulator.wtf emulators across multiple API levels. Excludes `volume_test.dart` due to emulator instability issues. |
| [test android emulator webview][test-android-emulator-webview] | PR, daily at 23:00 | Pixel7 | 31 | Flutter 3.50.x (stable) | `webview && android` | Runs webview-specific E2E tests on emulator.wtf. |
| [test flutter beta channel][test-flutter-beta] | Daily at 8:00, manual | Pixel7 | 35 | Flutter beta | — | Runs smoke test on Flutter beta channel using `example_test.dart` to verify Patrol compatibility with beta Flutter releases. |
| [test locales on android device][test-android-locales] | Every 12h | MediumPhone.arm | 36 | Flutter 3.50.x (stable) | `locale_testing_android` | Tests locale support on Developer Device Platform for English, French, German, Polish, and Japanese locales. Excludes `web/`, `native_tests/`, and `volume_test.dart`. |

### iOS Testing

| Workflow name | Triggered | Device name | iOS version | Flutter version | Tags | Description |
|--------------|-----------|-------------|-------------|----------------|------|-------------|
| [test ios device][test-ios-device] | Weekly Mon 06:00 UTC | iPhone 16 Pro | 18.3 | Flutter 3.50.x (stable) | `ios && physical_device` | Runs E2E tests on a Developer Device Platform physical device and uploads a video of each failed test as an artifact. Excludes `native_tests/`, `overflow_test.dart`, and specific permission tests (`clear_permissions_test.dart`, `deny_many_permissions_test.dart`, `deny_many_permissions_twice_test.dart`) because camera permissions are not cleared between tests on physical devices. |
| [test ios permissions][test-ios-permissions] | PR, only for changes to `packages/patrol/darwin/**`, `packages/patrol_cli/lib/src/ios/**`, `dev/e2e_app/patrol_test/permissions/**` or the workflow | iPhone 17 | 26.2 | Flutter 3.50.x (stable) | — | Runs `clear_permissions_denied_location_test.dart` and `clear_permissions_location_always_test.dart` with `--clear-permissions`, once with build-time and once with runtime test discovery (`--no-emit-test-manifest`). Both need every permission dialog again in each test, so they fail if the reset is skipped or runs before the wrong test. Uploads the xcresult on failure. Timeout: 40 minutes. |
| [test ios simulator][test-ios-simulator] | PR only | iPhone 17 | 26.2 | Flutter 3.50.x (stable) | `ios && simulator` | Runs E2E tests on iOS simulator. Triggers on PR for changes to packages, e2e_app, and schema (excludes docs). Excludes `web/` directory, `volume_test.dart`, `service_bluetooth_test.dart`, and permission tests (`clear_permissions_test.dart`, `deny_many_permissions_twice_test.dart`, `permissions_many_test.dart`). Records one MP4 per test case via `patrol test --record-video` (saved to `dev/e2e_app/videos`, uploaded as artifacts with a download link in the job summary) plus simulator logs. Uses xcresultparser to generate JUnit reports and converts them to CTRF format for test reporting. Pins iOS runtime via `--ios 26.2` during `patrol test` and runs with `--full-isolation`. Timeout: 30 minutes. |
| [test ios simulator webview][test-ios-simulator-webview] | Monthly on 1st | iPhone 17 Pro | 26.2 | Flutter 3.50.x (stable) | `webview && ios` | Runs webview-specific E2E tests on iOS simulator (`macos-latest`, 40 min timeout). Uses the same `patrol test --record-video` per-test recording and xcresult → JUnit → CTRF reporting flow as [test ios simulator][test-ios-simulator]. Excludes `web_example_test.dart` and `volume_test.dart`. |
| [test locales on ios device][test-ios-locales] | No | iPhone 16 Pro | 18.3 | Flutter 3.50.x (stable) | `locale_testing_ios` | Tests locale support on Developer Device Platform for English, French, German, Polish, and Japanese locales (language-region, for example `pl-PL`). Excludes `web_example_test.dart`. Manual only, not verified on Developer Device Platform yet. |

### Other Platform Testing

| Workflow name | Triggered | Flutter version | Tags | Description |
|--------------|-----------|----------------|------|-------------|
| [test flutter main channel][test-flutter-main] | Weekly Tue 4:00 UTC, manual | Flutter master | — | Rebases `fix/flutter-patrol-tests` onto `master`, then runs internal tests (`flutter analyze` + `flutter test` on `patrol_finders` and `patrol_cli`) against Flutter main channel. Always creates a PR with test results. Sends Slack notification on failure when triggered by schedule. |
| [test web][test-web] | No | Flutter 3.50.x (stable) | — | Runs web-specific E2E tests on Chrome in headless mode. Triggers on PR for web-related changes. Uses target file instead of tags. |
| [test macos][test-macos] | PR, daily at 00:00 UTC | Flutter 3.50.x (stable) | — | Runs E2E tests on macOS desktop platform. Triggers on PR for changes to packages, e2e_app, and schema (excludes docs). Runs tests from `patrol_test/macos` directory. Uses xcresultparser to generate JUnit reports and converts them to CTRF format for test reporting. |
| [test patrol develop][test-patrol-develop] | PR (opened/synchronize on package, e2e_app, and schema changes; excludes docs), manual | Flutter 3.50.x (stable) | — | Tests `patrol develop` command on Linux (Android emulator, API 34) and macOS (iOS simulator: iPhone 17 on iOS 26.2). The macOS job pins simulator runtime and passes `--ios 26.2` to `patrol_develop_test.dart` to keep xcode destination selection deterministic. Timeout: 30 minutes per job. |

## Package Preparation (CI) Workflows

| Workflow name | Triggered | Dart/Flutter version | Description |
|--------------|---------|---------------------|-------------|
| [patrol prepare][patrol-prepare] | PR (on patrol package changes), manual | Flutter 3.50.x (stable) | Runs CI checks for the `patrol` package: Android builds (Windows/Linux), Darwin code formatting (swift-format, clang-format), Flutter tests, analyzer, formatter, schema regeneration, and a [pana][pana-score-action] pub.dev score check (non-blocking). |
| [patrol_cli prepare][patrol_cli-prepare] | PR (on patrol_cli changes), manual | Flutter 3.50.x (stable) | Runs CI checks for `patrol_cli` package on Ubuntu and Windows: builds executable, runs tests, analyzer, formatter, pub publish dry-run, and a [pana][pana-score-action] pub.dev score check (non-blocking). |
| [patrol_finders prepare][patrol_finders-prepare] | PR (on patrol_finders changes), manual | Flutter 3.50.x (stable) | Runs CI checks for `patrol_finders` package: tests, analyzer, formatter, pub publish dry-run, and a [pana][pana-score-action] pub.dev score check (non-blocking). |
| [patrol_log prepare][patrol_log-prepare] | PR (on patrol_log changes), manual | Flutter 3.50.x (stable) | Runs CI checks for `patrol_log` package: analyzer, formatter, pub publish dry-run, and a [pana][pana-score-action] pub.dev score check (non-blocking). |
| [patrol_devtools_extension prepare][patrol_devtools_extension-prepare] | PR (on devtools extension changes), manual | Flutter 3.50.x (stable) | Runs CI checks for DevTools extension: tests, analyzer, formatter, and builds extension. |
| [adb prepare][adb-prepare] | PR (on adb package changes), manual | Dart 3.8, Dart 3.14 | Runs CI checks for `adb` package: tests on Dart 3.8 (the lowest supported version, without `leancode_lint`, which needs a newer Dart) and Dart 3.14, plus analyzer, formatter, pub publish dry-run on Dart 3.14, and a [pana][pana-score-action] pub.dev score check (non-blocking). |
| [prepare e2e_app][prepare-e2e_app] | PR (on all changes except docs), manual | Flutter 3.50.x (stable) | Runs CI checks for E2E test app: Android builds (Windows/Linux) with ktlint, iOS builds with swift-format/clang-format and unit tests, Flutter tests, analyzer, and formatter. |
| [patrol_gen prepare][patrol_gen-prepare] | PR (on patrol_gen changes), manual | Dart 3.14 | Runs CI checks for patrol contracts generator: analyzer and formatter. |
| [patrol_mcp prepare][patrol_mcp-prepare] | PR (on patrol_mcp changes), manual | Dart (stable) | Runs the MCP server checks on Ubuntu and Windows against the newest and floor `patrol_cli` (from pub.dev): a smoke test (starts, handshakes, shuts down on stdin EOF), unit tests (`dart test`), and a [pana][pana-score-action] pub.dev score check (non-blocking). The floor run guards against a stale `patrol_cli` constraint. |
| [patrol_mcp cli-compat][patrol_mcp-cli-compat] | PR (on patrol_cli `lib/` or pubspec changes), manual | Flutter 3.50.x (stable) | Non-blocking: builds `patrol_mcp` against the PR's local `patrol_cli` and warns (annotation + job summary, never fails CI) if the barrel API it consumes broke. |

Package-level `pana` scoring only runs for packages published to pub.dev (`patrol`, `patrol_cli`, `patrol_finders`, `patrol_log`, `adb`, `patrol_mcp`) — `patrol_devtools_extension` and `patrol_gen` set `publish_to: none` and are skipped. Each of those prepare workflows has a dedicated `pana-score` job that runs the [pana-score][pana-score-action] composite action from `leancodepl/mobile-tools`, which scores the package the same way pub.dev would, publishes a `pana (<package>)` commit status, and writes a Markdown breakdown to the job summary. The step uses `continue-on-error: true` so a low score is informational and never blocks the PR.

## Publishing Workflows

| Workflow name | Triggered | Description |
|--------------|---------|-------------|
| [patrol publish][patrol-publish] | Tag push (`patrol-v*`) | Publishes `patrol` package to pub.dev. Builds DevTools extension before publishing. Sends Slack notification for releases. |
| [patrol_cli publish][patrol_cli-publish] | Tag push (`patrol_cli-v*`) | Publishes `patrol_cli` package to pub.dev. Verifies version consistency. Sends Slack notification for releases. |
| [patrol_finders publish][patrol_finders-publish] | Tag push (`patrol_finders-v*`) | Publishes `patrol_finders` package to pub.dev. Sends Slack notification for releases. |
| [patrol_log publish][patrol_log-publish] | Tag push (`patrol_log-v*`) | Publishes `patrol_log` package to pub.dev. Sends Slack notification for releases. |
| [adb publish][adb-publish] | Tag push (`adb-v*`) | Publishes `adb` package to pub.dev. |

### Android Emulator Tests on PRs

The emulator tests are split so that PR code, including PRs from forks, never runs next to the emulator.wtf token:

1. [test android emulator][test-android-emulator] and [test android emulator webview][test-android-emulator-webview] run on `pull_request`, schedule and `workflow_dispatch`. They build the app and test APKs once, with no secrets, and upload them as the `e2e-apks` artifact.
2. [run android emulator][run-android-emulator] starts on `workflow_run` when a build succeeds. It runs only from master, takes `emulatorwtf.yaml` from master, runs the APKs on emulator.wtf with the token, and never executes anything from the build.
3. It reports each run as an `e2e android / API <n>` or `e2e android / webview` commit status on the PR's head commit, linking to its run. The run summary lists the failed tests, so contributors without emulator.wtf access can see them.

On a fork PR, a maintainer reviews the changes and approves the workflows; nothing else is needed. To run the tests again for a build, start [run android emulator][run-android-emulator] on master with `workflow_dispatch` and the build's run ID, within 7 days of the build (the APK artifact expires after that). The results come from an APK the PR built, so on fork PRs they are informative, and the scheduled runs on master stay the trusted signal.

Because the builds run on `pull_request`, GitHub takes their definition from the PR merged into its base branch. A PR into `release/5.0` therefore builds with the Flutter version pinned on `release/5.0`. Changes to `run-android-emulator.yaml` or `emulatorwtf.yaml` take effect only once they are on master.

[label pull request][label_pull_request] is the only workflow on `pull_request_target`, so it can label fork PRs too. It doesn't check out PR code. From December 2, 2026, GitHub blocks `pull_request_target` in public repositories unless an Actions event policy allows it, so this workflow needs such a policy.

## Semver Check Workflows

| Workflow name | Runs on | Description |
|--------------|---------|-------------|
| [patrol check semver][patrol-check-semver] | PR (on patrol package changes) | Runs `dart-apitool` against the last stable `patrol` release and reports the recommended version in a `semver (patrol)` commit status. Fails only on `release/*` branches. |
| [patrol_finders check semver][patrol_finders-check-semver] | PR (on patrol_finders changes) | Runs `dart-apitool` against the last stable `patrol_finders` release and reports the recommended version in a `semver (patrol_finders)` commit status. Fails only on `release/*` branches. |
| [patrol_log check semver][patrol_log-check-semver] | PR (on patrol_log changes) | Runs `dart-apitool` against the last stable `patrol_log` release and reports the recommended version in a `semver (patrol_log)` commit status. Fails only on `release/*` branches. |

All three use the local [check-semver][check-semver-action] composite action. It diffs the package's public API against its newest non-dev `<package>-v*` tag on pub.dev, posts the version it would release as next (e.g. `4.11.0 recommended (non-breaking changes)`) as a `semver (<package>)` commit status, and writes the full list of API changes to the job summary. Feature PRs don't bump `pubspec.yaml`, so on any branch other than `release/*` the check always succeeds and is only informational; on a `release/*` branch a pubspec version lower than the recommended one fails the check.

## Documentation Workflows

| Workflow name | Runs on | Description |
|--------------|---------|-------------|
| [Vercel Production Deployment][docs-production] | Push to master (on docs changes) | Deploys documentation to Vercel production environment. Uses Node.js 24. Runs Vercel CLI steps from the repository root so the Vercel project root resolves to `docs_app`. |
| [Vercel Preview Deployment][docs-preview] | PR (on docs changes) | Deploys documentation preview to Vercel with stable PR-specific alias. Comments preview URL on PR. Uses Node.js 24. Runs Vercel CLI steps from the repository root so the Vercel project root resolves to `docs_app`. |

## Utility Workflows

| Workflow name | Triggered | Description |
|--------------|---------|-------------|
| [Verify Version Compatibility][verify_compatibility] | PR/push (on compatibility checker changes) | Runs compatibility tests and verifies compatibility tables are up-to-date. |
| [check skills][check-skills] | PR (on `skills/`, `.agents/skills/`, `.claude/skills`, or script changes), manual | Validates the agent-skills setup via `tool/check_skills.sh`: the `.claude/skills` symlink resolves to `.agents/skills`, and every `SKILL.md` has valid frontmatter (`name` matches its folder and is kebab-case, plus a non-empty `description`). |
| [run android emulator][run-android-emulator] | After an emulator build (`workflow_run`) | Runs the APKs from [test android emulator][test-android-emulator] and [test android emulator webview][test-android-emulator-webview] on emulator.wtf and reports commit statuses. See [Android Emulator Tests on PRs](#android-emulator-tests-on-prs). |
| [send slack message][send-slack-message] | Reusable workflow | Reusable workflow for sending test results notifications to Slack. Invoked by test workflows; the Slack step runs only when `github.event_name == 'schedule'` in the **caller** workflow (so scheduled cron runs notify; PR, push, `workflow_dispatch`, and other triggers do not). A caller on `workflow_run` passes the original event as `TRIGGER_EVENT`. |
| [label pull request][label_pull_request] | All PRs | Automatically labels PRs based on changed files. |
| [Add prioritized issues to project][add-to-project] | Issue labeled (P0, P1, P2) | Automatically adds prioritized issues to GitHub project board. |
| [Potential Duplicates][potential-duplicates] | Issue opened/edited | Automatically detects and labels potential duplicate issues using similarity threshold. |
| [contribution check][contribution-check] | Issue opened/edited/reopened, `skip-issue-check` label added/removed on an issue; every 15 minutes (PR sweep); manual run with a PR number | Deterministic check (no AI) that issues follow the issue forms and PRs follow the PR template: required fields filled in (no placeholders), exact `patrol`/`patrol_cli`/Flutter versions, a linked issue for every PR (except `chore:`/`ci:`/`docs:`/`release:` titles or the `skip-issue-check` label, honoured only when added by someone with triage access), concrete evidence that the change was run, and exactly one "AI usage" option. Keeps a single sticky checklist comment updated and adds `needs more info` (plus `waiting for response` on issues, which [close inactive issues][close-inactive-issues] then closes after 7 days); removes only the labels it added once the item is complete. Ignores items created before the `CONTRIBUTION_CHECK_SINCE` repository variable, bot authors and draft PRs. Does not use `pull_request_target`: PRs are read through the API by a scheduled sweep, and PR code is never checked out or executed. Logic and unit tests live in `.github/scripts/contribution-check{,.test}.js` (`node --test .github/scripts/contribution-check.test.js`). |
| [test contribution check][test-contribution-check] | PR (on the contribution check script, its tests or the workflow), manual | Runs the contribution check's unit tests: `node --test .github/scripts/contribution-check.test.js`. |
| [close inactive issues][close-inactive-issues] | Schedule (hourly), issue comment | Closes issues labeled "waiting for response" after 7 days of inactivity. |
| [lock closed issues][lock-closed-issues] | Schedule (hourly) | Locks closed issues after 7 days of inactivity. |

## Schedule Summary

- **Every 12 hours**: [test android emulator][test-android-emulator], [test locales on android device][test-android-locales]
- **Weekly (Monday 06:00 UTC)**: [test android device][test-android-device], [test ios device][test-ios-device]
- **Daily at 00:00 UTC**: [test macos][test-macos]
- **Daily at 23:00 UTC**: [test android emulator webview][test-android-emulator-webview]
- **Weekly (Tuesday 04:00 UTC)**: [test flutter main channel][test-flutter-main]
- **Daily at 10:00 UTC**: [test flutter beta channel][test-flutter-beta]
- **Monthly (1st day)**: [test ios simulator webview][test-ios-simulator-webview]
- **Every 15 minutes**: [contribution check][contribution-check] (PR sweep)
- **Hourly**: [close inactive issues][close-inactive-issues], [lock closed issues][lock-closed-issues]

## Notes

- Most test workflows run on Flutter 3.50.x from the stable channel
- Test workflows use various testing services:
  - Developer Device Platform (DDP, the Firebase Test Lab successor) for Android/iOS physical devices
  - emulator.wtf for Android emulators
  - Local simulators/emulators for iOS/Android simulator tests
- Test workflows that call the reusable [send slack message][send-slack-message] workflow only post to Slack when the **caller** was started by a `schedule` event (see workflow `if` on the Slack step)
- All publish workflows require tag pushes with specific prefixes and send Slack notifications for non-prerelease versions
- Documentation deployments use Vercel with Node.js 24. The docs workflows copy `docs/` into `docs_app/docs`, then run Vercel CLI commands from the repository root so Vercel's configured `docs_app` root is not applied twice.
- Android projects use Kotlin 2.1.0 for compatibility with Java 21 and modern Flutter tooling

### Tag-Based Test Selection

Test workflows use a tag-based system to select which tests to run. Tests are tagged in their source files using the `tags` parameter.

All tests in both the main `patrol_test` directory and the `patrol_test/native_tests` directory use the same tagging system.

**Common tags:**
- **Platform**: `android`, `ios`, `web`, `macos`
- **Environment**: `physical_device`, `emulator`, `simulator`
- **Features**: `webview`, `locale_testing_android`, `locale_testing_ios`

**Tag filtering in workflows:**

Workflows use the `--tags` flag with boolean expressions to select which tests to run:
- `--tags='android && physical_device'` - Tests must have BOTH tags
- `--tags='android && emulator'` - Tests with android AND emulator tags
- `--tags='webview && ios'` - Tests with webview AND ios tags
- `--tags='ios && simulator'` - Tests with ios AND simulator tags
- `--tags='ios && physical_device'` - Tests with ios AND physical_device tags

A test is selected if it matches ALL conditions in the boolean expression (AND operator). Tests can declare multiple tags in their `tags` parameter array, and the workflow filter will match tests that satisfy the expression.

**Test directories:**
- `dev/e2e_app/patrol_test/` - Main test directory with platform.mobile API tests
- `dev/e2e_app/patrol_test/native_tests/` - Tests using deprecated native/native2 API (both directories use the same tagging system)

**Test exclusions for physical device workflows:**
- Physical device workflows ([test android device][test-android-device], [test ios device][test-ios-device]) exclude the entire `patrol_test/native_tests/` directory to reduce test duration on expensive cloud testing infrastructure
- This is configured using the `--exclude` flag: `--exclude=patrol_test/web/,patrol_test/native_tests/,patrol_test/volume_test.dart`

<!-- Link definitions -->
[test-android-device]: workflows/test-android-device.yaml
[test-android-emulator]: workflows/test-android-emulator.yaml
[test-android-emulator-webview]: workflows/test-android-emulator-webview.yaml
[run-android-emulator]: workflows/run-android-emulator.yaml
[test-android-locales]: workflows/test-android-locales.yaml
[test-flutter-beta]: workflows/test-flutter-beta.yaml
[test-flutter-main]: workflows/test-flutter-main.yaml
[test-ios-device]: workflows/test-ios-device.yaml
[test-ios-permissions]: workflows/test-ios-permissions.yaml
[test-ios-simulator]: workflows/test-ios-simulator.yaml
[test-ios-simulator-webview]: workflows/test-ios-simulator-webview.yaml
[test-ios-locales]: workflows/test-ios-locales.yaml
[test-web]: workflows/test-web.yaml
[test-macos]: workflows/test-macos.yaml
[test-patrol-develop]: workflows/test-patrol-develop.yaml
[patrol-prepare]: workflows/patrol-prepare.yaml
[patrol_cli-prepare]: workflows/patrol_cli-prepare.yaml
[patrol_finders-prepare]: workflows/patrol_finders-prepare.yaml
[patrol_log-prepare]: workflows/patrol_log-prepare.yaml
[patrol_devtools_extension-prepare]: workflows/patrol_devtools_extension-prepare.yaml
[adb-prepare]: workflows/adb-prepare.yaml
[prepare-e2e_app]: workflows/prepare-e2e_app.yaml
[patrol_gen-prepare]: workflows/patrol_gen-prepare.yaml
[patrol_mcp-prepare]: workflows/patrol_mcp-prepare.yaml
[patrol_mcp-cli-compat]: workflows/patrol_mcp-cli-compat.yaml
[patrol-publish]: workflows/patrol-publish.yaml
[patrol_cli-publish]: workflows/patrol_cli-publish.yaml
[patrol_finders-publish]: workflows/patrol_finders-publish.yaml
[patrol_log-publish]: workflows/patrol_log-publish.yaml
[adb-publish]: workflows/adb-publish.yaml
[patrol-check-semver]: workflows/patrol-check-semver.yaml
[patrol_finders-check-semver]: workflows/patrol_finders-check-semver.yaml
[patrol_log-check-semver]: workflows/patrol_log-check-semver.yaml
[check-semver-action]: actions/check-semver/action.yaml
[docs-production]: workflows/docs-production.yaml
[docs-preview]: workflows/docs-preview.yaml
[verify_compatibility]: workflows/verify_compatibility.yml
[send-slack-message]: workflows/send-slack-message.yaml
[label_pull_request]: workflows/label_pull_request.yaml
[add-to-project]: workflows/add-to-project.yaml
[potential-duplicates]: workflows/potential-duplicates.yaml
[contribution-check]: workflows/contribution-check.yaml
[close-inactive-issues]: workflows/close-inactive-issues.yaml
[lock-closed-issues]: workflows/lock-closed-issues.yaml
[check-skills]: workflows/check-skills.yaml
[test-contribution-check]: workflows/test-contribution-check.yaml
[pana-score-action]: https://github.com/leancodepl/mobile-tools/tree/master/.github/actions/pana-score
