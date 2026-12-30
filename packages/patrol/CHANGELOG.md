## Unreleased

- Fix `RunnerUITests` failing to build on iOS and macOS without the patrol CLI, for example from Xcode
  or with `xcodebuild build-for-testing`: `FULL_ISOLATION` and `CLEAR_PERMISSIONS` were undeclared, and
  Patrol's native classes, such as `PatrolServer`, were missing. Both flags are now off unless set. As
  Patrol's native code is built only by the CLI, a runner built without it has a single test that fails
  and says so. Requires the next `patrol_cli` 5.0 version. (#3564)
- Fix permission methods such as `grantPermissionWhenInUse` and `denyPermission` failing on iOS 27.2
  and newer with "Multiple matching elements found", which left the dialog open. The permission
  dialog there lists the same button twice, one inside the other, and Patrol now taps the first. (#3340)
- Replace `custom_lint` with `leancode_lint` 28, which runs as an analyzer plugin, and fix the new lint warnings. No behavior changes. (#3523)

## 5.0.0-dev.3

- Device-farm coverage works with the `:patrolTest` layout, `phases()` included. The Dart coverage
  is now gzipped, about 5x smaller, which fixes coverage of long test runs on device farms. The
  dart-defines are renamed to `PATROL_FARM_COVERAGE*`; the `PATROL_BS_COVERAGE*` names still work.
  Requires `patrol_cli` 5.0.0-dev.3. (#3476)
- List Linux and Windows as supported platforms on pub.dev, next to Android, iOS, macOS and
  web. (#3500)
- Fix `patrol develop` never reporting the end of a run, so `patrol mcp` waited for it until the timeout,
  when the file ends with skipped tests, a skipped group or a test that is not a `patrolTest`, or
  skips every test. The last test that runs reports the end, and a test whose `setUp` throws or a
  `setUpAll` that throws is reported as failed. (#3460)
- Agent skills: `patrol-write-test` now covers what a new session resets and never edits the
  generated `test_bundle.dart`; `patrol-migrate-from-maestro` covers WebView text entry,
  never-settling screens and host helpers. (#3472, #3486, #3502, #3508)

## 5.0.0-dev.2

- Add Linux desktop support: Dart-side (Flutter) tests run on Linux, and native actions throw
  `UnsupportedError`. Adds `PatrolTargetPlatform.linux`. Requires `patrol_cli` 5.0.0-dev.2. (#3308)
- iOS and macOS release builds no longer contain Patrol's native code: Flutter adds dev dependencies
  to them (flutter/flutter#163874), so the plugin is built only when the patrol CLI builds the app
  for tests, and otherwise is an empty `PatrolPlugin`. The pod no longer depends on
  `CocoaAsyncSocket`; the server uses Network.framework. See `migration5.md`. (#3475)

## 5.0.0-dev.1

- **Breaking:** Require Flutter 3.44 and Dart 3.12 or newer. See `migration5.md`. (#3377)
- **Breaking:** Bump `minSdk` to 24 (Android 7.0), Flutter 3.44's minimum. See `migration5.md`.
  (#3378)
- **Breaking:** Bump the minimum macOS deployment target to 10.15, Flutter 3.44's minimum. See
  `migration5.md`. (#3378)
- **Breaking:** Remove the native API deprecated in 4.0: `$.native`, `$.native2`, `NativeAutomator`,
  `NativeAutomator2`, `NativeAutomatorConfig`, `NativeSelector`, `GetNativeViewsResult` and the
  `nativeAutomatorConfig` parameter of `patrolTest`. Use `$.platform`. `dart fix --apply` rewrites
  most of the calls. See `migration5.md`. (#3417)
- **Breaking:** Remove the `timeout` parameter of `PatrolBinding.runTest`, deprecated since 2.6.
  (#3417)
- **Breaking:** Bump `patrol_finders` to `^4.0.0-dev.1`: `$.pumpAndSettle()` and
  `$.pumpWidgetAndSettle()` return the number of pumped frames, and `$.pumpWidget()` takes named
  arguments. See `migration5.md` and the `patrol_finders` changelog. (#3448)
- **Breaking:** `PATROL_INTEGRATION_TEST_IOS_RUNNER` now runs both build-time and runtime test
  discovery: followed by `#include "PatrolGeneratedTests.inc"`, it runs the generated tests when the
  file declares any, and discovers tests at runtime otherwise. `..._STATIC_BASE` is a deprecated
  alias, and the 4.7.0 `..._STATIC_BEGIN`/`_END` macros are removed. See `migration5.md`. (#3395)
- **Breaking:** With build-time test discovery, a test the app registers that discovery didn't find
  (for example one behind `Platform.isAndroid`) fails every test of the run with the list of
  missing tests, instead of silently never running. Requires `patrol_cli` 5.0. (#3425)
- **Breaking:** `patrolTest` stops the text cursor from blinking, so actions no longer wait several
  seconds, or time out with `SettlePolicy.settle`, while a text field is focused on iOS (or a
  `CupertinoTextField` on any platform). To keep the blinking cursor, pass
  `deterministicCursor: false`. See `migration5.md`. (#3439)
- **Breaking:** `Selector.instance` now works on iOS: `tap`, `doubleTap`, `enterText` and
  `waitUntilVisible` target the n-th match instead of always the first. On macOS, `$.platform.tap`
  does too. On iOS and macOS, `waitUntilVisible` with `instance` now fails when there are fewer
  matches, instead of passing. (#3445)
- **Breaking:** `ObjCRunDartTestResponse`, which the iOS and macOS runner macros
  use, reports `result` and the next phase instead of `passed` and `skipped`. A
  `RunnerUITests.m` that copies a runner macro's body instead of expanding the
  macro has to read `result`. See `migration5.md`. (#3282)
- Experimental Windows support via `$.platform.windows` (out-of-process automator sidecar):
  find/tap/`enterText`/`pressKey`, `WindowsSelector` with optional `WindowsScope` (defaults to the
  app under test), and `WindowsKey` helpers. (#3183)
- Add the optional self-instrumenting Android `:patrolTest` layout, which runs JUnit outside the app
  process. The in-app `androidTest` layout remains supported. Needs `patrol_cli` 5.0: an older CLI
  still runs the empty `:app` androidTest. (#3280)
- Add `$.entrypointArgs` with the Dart entrypoint arguments the native side of the app passes to
  the test bundle (`dartEntrypointArgs` on Android, `entrypointArgs` on iOS and macOS). Needs
  `patrol_cli` 5.0. (#3366)
- Add `phases()` so a Patrol test can continue after the app is killed and
  relaunched (normal start or a deep link). Runs on iOS and on Android with the
  self-instrumenting `:patrolTest` layout; on macOS, web, Windows and the in-app
  Android layout, and with `--coverage`, a test with more than one phase fails
  before its first phase runs. Unsupported in `patrol develop`. A phase
  launched through a deep link needs iOS 16.4 or newer.
  See [Phased tests](https://patrol.leancode.co/documentation/phased-tests).
  (#3282)
- In a phase launched with `PatrolAppLaunch.deepLink`, report the default route
  name the native side started the engine with (on Android, the link's path)
  instead of the `/` flutter_test puts in its place. Other tests keep `/`. On
  iOS Flutter's built-in deep linking still does not receive that URL in a
  Patrol process; use a native initial-link plugin (for example `app_links`)
  there. (#3282)
- Add native screenshots on iOS: `screenshot_on_failure: true` and `$.takeNativeScreenshot('tag')`
  now work on simulators and physical devices. See the
  [docs](https://patrol.leancode.co/cli-commands/test#on-ios). (#3271)
- `PATROL_INTEGRATION_TEST_MACOS_RUNNER` runs build-time discovered tests the same way, so build-time
  test discovery works on macOS. (#3432)
- **`patrol develop` on web requires Flutter 3.47.0 or newer**, and `patrol_cli` exits with an error
  below it. Every other platform keeps working on 3.44.0. (#3040)
- Show the page's DOM in the Patrol DevTools extension on web, where the `flt-semantics` elements
  carry the roles, labels and text that web selectors match. (#3040)
- Report a failing test's details in `patrol develop`, not just that it failed. (#3040)
- Depend on Flutter's `FlutterFramework` Swift package when the app builds with Swift Package Manager,
  as Flutter 3.41+ expects from plugins. (#3377)
- Agent skills: `patrol-write-test` now covers the state a restart of a running session keeps,
  what a failed run leaves behind, assertions that cannot fail, steps a test does not need, and
  `settlePolicy` on screens with never-ending animations (#3430). `patrol-setup` covers the
  self-instrumenting Android layout (#3280) and sets up Patrol MCP as `patrol mcp` (#3368).
- `--full-isolation` deletes the app on iOS in seconds instead of minutes. When it cannot delete the
  app, the test fails instead of running in the previous install. (#3416)
- Update Playwright to 1.61.1 (Chromium 149). This fixes web tests failing on Ubuntu 26.04 (now
  `ubuntu-latest` on GitHub Actions) with "Playwright does not support chromium on
  ubuntu26.04-x64", and `npx playwright install` hanging on Node.js 26 and newer Node.js 24
  releases. With `--web-reporter junit`, some failures are now reported as `<error>` instead of
  `<failure>`. (#3401)
- Fix web test discovery failing with `page.goto: Timeout 30000ms exceeded` when a debug web build
  takes longer than 30 s to load, for example on a small CI runner. The setup navigation now waits
  up to 300 s, like the runner's other waits for the app. (#3389)
- Fix `patrol develop` on web slowing down and eventually hanging after a handful of hot restarts,
  with render assertions filling the console. Those assertions are no longer reported as failures
  of the running test. (#3040)
- Fix the Playwright develop driver idling forever after `flutter run` closes the browser. (#3040)
- Fix `doubleTap`, `enterText`, `waitUntilVisible`, `tapOnNotificationBySelector` and
  `getNativeViews` with a selector `instance` on Android failing with "instance() argument is not
  supported for BySelector". `tapOnNotificationBySelector` taps the n-th match, and `getNativeViews`
  returns every match, as on iOS. (#3445)
- Fix `enterText` and `enterTextByIndex` on iOS leaving a trailing newline in multi-line native text
  fields (for example the Messages compose field) with the default `KeyboardBehavior.showAndDismiss`,
  so selectors by the entered text didn't match. The keyboard still stays open in these fields.
  (#3449)

## 4.12.0

- Add Android code coverage for runs with the test orchestrator's `clearPackageData:true` on
  Android 12+: each test's coverage is appended to the coverage file as the `shell` user, so it no
  longer stops at the first test. `patrol coverage pull` needs `patrol_cli` 4.10.0 or newer to read
  the per-test runs. See the
  [docs](https://patrol.leancode.co/documentation/integrations/browserstack#dart-code-coverage-android).
  (#3359)
- Add `includeInvisibleNodes` to `$.platform.android.getNativeViews()` to keep the nodes some
  WebViews report as invisible, and `AndroidNativeView.isVisibleToUser` to tell them apart. (#3287)
- Add screenshots on web: `$.takeNativeScreenshot('tag')` and `screenshot_on_failure`. See the
  [docs](https://patrol.leancode.co/cli-commands/test#on-web). (#3047)
- Add R8 consumer rules to the Android plugin, so release-mode tests with minification enabled no
  longer need app-side keep rules for Patrol and the test runners, including `AndroidJUnit4` for the
  tests that build-time discovery generates. (#3334)
- Remove the placeholder `GoogleService-Info.plist` and `google-services.json` from the example
  app, so security scanners no longer flag the published package. (#3360)
- Import `package:flutter/widgets.dart` instead of `package:flutter/material.dart`, which Flutter
  3.47+ deprecates in favour of `package:material_ui`. (#3399)

## 4.11.0

- Add macOS platform automation via `$.platform.macos`: `tap` and `waitUntilVisible` for native
  views, `isAlertVisible` and `tapAlertButton` for `NSAlert`, and `tapMenu` for the application
  menu bar. See the
  [docs](https://patrol.leancode.co/documentation/native/feature-parity#macos-specific-features).
  (#3251)
- Add experimental `$.platform.mobile.setFoldPosture`, which folds and unfolds a foldable device:
    - on Android 12+, a foldable device or emulator; `$.platform.android.resetFoldPosture` gives
      the posture back to the hinge.
    - on iOS, a foldable simulator, also by angle with `$.platform.ios.setHingeAngle`. It works only
      on simulators run by `patrol test` or `patrol develop`. Requires `patrol_cli` 4.9.0 or newer.
      (#3336)
- Add Dart code coverage for BrowserStack and other Android device farms (emulator.wtf, Firebase
  Test Lab). Build with `--dart-define=PATROL_BS_COVERAGE=true` and
  `--dart-define=PATROL_BS_COVERAGE_PACKAGES=^package:my_app/`, and the Android test runner merges
  Dart line coverage into the JaCoCo `.ec` file the farm collects, counting never-executed lines
  the way `flutter test --coverage` does. `patrol coverage pull` (`patrol_cli` 4.9.0 or newer)
  splits it into `jacoco.exec` and `patrol_lcov.info`. See the
  [docs](https://patrol.leancode.co/documentation/integrations/browserstack#dart-code-coverage-android).
  (#3066)
- Bundle the Patrol [agent skills](https://github.com/leancodepl/patrol/tree/master/skills) with
  the package. Install them with
  `dart run skills@ get --agent claude -p patrol -s patrol-setup -s patrol-write-test` (or
  `--agent cursor`, …) on Dart 3.12+; see the catalog for the other skills and older SDKs. (#3299)
- Add the `patrol-migrate-from-maestro` agent skill: migrates Maestro UI flows to Patrol tests,
  with a Maestro-to-Patrol command mapping. (#3317)
- Allow `equatable` 3.x by widening the constraint to `>=2.1.0 <4.0.0`, and require `patrol_log`
  ^0.10.2, which allows it too. Apps still on `equatable` 2.x keep resolving. (#3322)
- Fix failure messages of tests run in profile or release mode showing
  `Instance of 'FlutterErrorDetails'` instead of the actual error. (#3325)
- Fix `web_runner` ignoring its 60 s / 120 s / 300 s waits for the app to initialise, report its
  tests and expose `__patrol__runTest`: Playwright's 30 s default applied instead, so slow first
  loads failed. (#3307)
- Fix the web runner ignoring `--web-ignore-https-errors` while it reads the list of tests, which
  ended a run against an https web server with `Total: 0`. (#3314)

## 4.10.0

- Build-time test discovery (experimental): replace the `STATIC_BEGIN`/`_END` pair in
  `RunnerUITests.m` with `PATROL_INTEGRATION_TEST_IOS_RUNNER_STATIC_BASE(RunnerUITests)`. Requires
  `patrol_cli` 4.8.0 or newer. See the
  [docs](https://patrol.leancode.co/documentation/ci/build-time-test-discovery).
- Add `patrolTargetPlatform`, for deciding whether a test is registered. (#3241)
- Add opt-in native failure screenshots and `$.takeNativeScreenshot('tag')` on Android. Requires
  `patrol_cli` 4.8.0 or newer. See the
  [docs](https://patrol.leancode.co/cli-commands/test#screenshots). (#3222)
- Add Korean (ko) language support for native OS interactions. (#2303)
- Fix third-party `AccessibilityService`s being suppressed during the test session, which regressed
  in 4.8.0. Configurable with `AndroidAutomatorConfig.dontSuppressAccessibilityServices`. (#3227)
- Fix every test running twice under tools that instrument the APK directly (Firebase Test Lab,
  saucectl, emulator.wtf, Marathon) with build-time test discovery on Android.
- Fix a test name containing `/` crashing Android Test Orchestrator. (#3259)
- Fix a run hanging on a test the app skips or doesn't have. (#3241)
- Fix `Failure.details` being `null` for exceptions thrown after the test body. (#3252)
- Fix `pickImageFromGallery` on Android API 36. (#3254)
- Fix uncaught exceptions passing silently in `patrol develop`. (#3200)

## 4.9.0

- Fix macOS builds failing with `module 'PatrolImpl' not found` under Swift Package Manager (#3177). The public `patrol` module no longer `@import`s the Swift implementation; `PatrolPlugin` is ObjC and macro-facing types are declared as ObjC interfaces in the umbrella, so app builds and RunnerUITests keep working with a single `@import patrol` / `import patrol`.
- Add Marathon integration for running Patrol tests on Android and iOS simulators. See the [Marathon integration guide](https://patrol.leancode.co/documentation/integrations/marathon).
- Support build-time test discovery: add the static iOS runner macros
  (`PATROL_INTEGRATION_TEST_IOS_RUNNER_STATIC_BEGIN`/`_END`), so each Dart test can be compiled
  into a real native test instead of being registered after the app launches. (#3197)
- Fix `AndroidNativeView.visibleBounds` always having zero height. (#3202)
- Collect Chrome JavaScript coverage in the web runner when `patrol test --coverage` runs on the web platform.

## 4.8.0

- Wire additional Playwright browser launch and context options into the web runner config, configurable through the matching `patrol_cli` `--web-*` flags: (#3155)
  - channel
  - executable path
  - slow-mo
  - Chromium sandbox
  - downloads path
  - ignore default args
  - proxy
  - browser timeout
  - traces dir
  - bypass CSP
  - ignore HTTPS errors
  - offline
  - HTTP credentials
  - extra HTTP headers
  - screenshot
  - trace
  - storage state
  - accept downloads
- Add support for Patrol extensions. (#3160)
- Bump ktor packages. (#3187)
- Fix incorrect test description in the failure log entry when a test fails in `patrol develop` (hot restart) mode. (#3167)

## 4.7.1

- Add a Swift Package Manager support note to the README.

## 4.7.0

- Add Swift Package Manager (SPM) support for iOS and macOS. CocoaPods remains supported for projects that have not migrated to SPM.
- Fix iOS/macOS regular app builds failing with undefined XCTest symbols when using SPM.
- Add multi-tab browser support for web tests: `openNewPage`, `closePage`, `switchToPage`, `switchToInitialPage`, `getPages`, `getCurrentPage`, `getCurrentPageUrl`, `waitForPopup`. (#2871)
- Fix `patrol develop` on iOS Simulator timing out after ~6 minutes with "Test runner never began executing tests after launching". Requires a matching `patrol_cli` version that sets `PATROL_DEVELOP`. (#3139)
- Fix iOS tests failing on devices whose name contains a comma.
- Fix a crash when an `IOSSelector` has no arguments needed for creating `NSPredicate` for textfield. (#3053)
- Fix macOS build by implementing `sendKeyboardEnter` in `MacOSAutomator`. (#3105)
- Add `sendKeyboardEnter` method for `MobileAutomator`. (#2748)
- Add Japanese (ja) language support for native OS interactions.
- Migrate Japanese text resources to SPM (#3128)
- Use HttpMultiServer and Ktor for handling raw HTTP requests. (#2645)
- Migrate to built-in Kotlin (#3084).
- Bump `equatable` to `^2.1.0` and migrate generated platform contracts from deprecated `EquatableMixin` to `with Equatable`.
- Bump `patrol_finders` to `^3.6.0`.
- Bump `patrol_log` to `^0.10.0`.

This version requires version `4.5.0` of `patrol_cli` package.

## 4.6.1

- Fix changelog

## 4.6.0

- Fix generated API docs links for public Patrol types.
- Add `tapBackToPreviousAppButton` method to `$.platform.ios`. (#3015)
- Bump `patrol_log` to `^0.9.0`.
- Bump `patrol_finders` to `^3.4.0`.
- Add `allowPermission` method to `AndroidAutomator`.

## 4.5.0

- Fix `appId` not being passed down on `$.platform.mobile.enterText` and `$.platform.mobile.enterTextByIndex` (#2992)
- Bump `patrol_log` to `^0.8.0`.
- Signal develop session completion via `ConfigEntry.developCompletedKey`.

## 4.4.0
- Add support for emulators with API lvl 36 for pickMultipleImagesFromGallery method. (#2977)
- Fix `tapOnNotification` on iOS physical devices to Open button when tapping on notification. (#2972)
- Fix `takeCameraPhoto` do not accept location permission dialog on Pixel physical devices. (#2972)
- Fix `takeCameraPhoto` on Android to use fallback button if done button is not visible. (#2974)
- Reflect failed tests in Playwright report. (#2970)
- Add `stopMockLocation` method to `PlatformAutomator` and make mockLocation method less flaky (#2937)
- Fix matching test entries to produce test summary. (#2998)

## 4.3.0

- Fix WASM compatibility by migrating conditional imports from `dart.library.html` to `dart.library.js_interop`. (#2960)

## 4.2.0

- Improve setup error reporting for Patrol Web failures. (#2928)
- Fix `tapOnNotificationByIndex` and `getNotifications` on iOS 18+ to use consistent indexing with other systems. (#2899)
- Fix Android native automator error logs to use `AndroidAutomatorClientException` instead of `IosAutomatorClientException`.
- Allow to pass additional web browser args through `web-browser-args`. (#2932)

# 4.1.1

- Fix Android permission dialog not being tapped with `grantPermissionWhenInUse`.(#2876)
- Fix iOS `tapOnNotificationBySelector` to support `text` parameter. (#2898)
- Bump `patrol_log` to `0.7.0`. (#2917)
- Bump `patrol_finders` to `3.1.0`. (#2917)

## 4.1.0

- Add `PlatformAutomator` to exports. (#2833)

## 4.0.1

- Remove dependency on `js`. (#2831)

## 4.0.0

Patrol 4.0 is here!

Read the article announcing Patrol 4.0 [here](https://leancode.co/blog/patrol-4-0-release).

- New API for native/platform interactions:
  - Introduce new way of communicating with platform (`PlatformAutomator`). (#2789)
  - Deprecate `NativeAutomator` and `NativeAutomator2`. (#2789)

- Add support for running Patrol tests on Web:
  - Create `WebAutomator` that handles numerous interactions with native browser:
    - `enableDarkMode`, `disableDarkMode`,
    - `tap`,
    - `enterText`,
    - `scrollTo`,
    - `grantPermissions`, `clearPermissions`,
    - `addCookie`, `getCookies`, `clearCookies`,
    - `pressKey`, `pressKeyCombo`,
    - `uploadFile`, `verifyFileDownloads`,
    - `goBack`, `goForward`,
    - `acceptNextDialog`, `dismissNextDialog`,
    - `resizeWindow`,
    - `setClipboard`, `getClipboard`.
  - Introduce support for web-related flags:
    - `--web-results-dir`, `--web-report-dir`, `--web-reporter`,
    - `--web-timeout`, `--web-global-timeout`, `--web-retries`,
    - `--web-workers`, `--web-shard`,
    - `--web-video`, `--web-headless`,
    - `--web-locale`, `--web-timezone`, `--web-color-scheme`,
    - `--web-geolocation`, `--web-permissions`,
    - `--web-user-agent`, `--web-viewport`.
- Add support for configurable test directory via `test_directory` option in `pubspec.yaml`. (#2728)
- Introduces *experimental* `--full-isolation` flag that uninstall the app between each run on iOS Simulator. (#2803)
- Bump `patrol_log` to `0.6.0`.

- **BREAKING CHANGE**
  - Change default test directory from `integration_test` to `patrol_test`. (#2728)

This version requires version `4.0.0` of `patrol_cli` package.

## 3.20.0

- Add `--build-name` and `--build-number` flags to `patrol test`, `patrol develop`, and `patrol build` commands. (#2590)
- Extend `$.native.enterText()` on Android to support `AutoCompleteTextView`. (#1162)
- Add support for enabling/disabling wifi on iOS 18. (#2719)

This version requires version 3.11.0 of `patrol_cli` package.

## 3.19.0

- Fix logging for `$.native.pullToRefresh()` and `$.native.swipeBack()`. (#2707)
- Fix `$.native.enableDarkMode()` and `$.native.disableDarkMode()` on iOS 18 simulators. (#2705)
- Add support for de, fr and pl languages for native methods that operates on strings. (#2659)
- Add support for gallery permission dialog on iOS 17. (#2659)
- Keep the app running after last step in patrol develop. (#2693)

## 3.18.0

- Bump `leancode_lint` to `17.0.0`.
- Bump `patrol_log` to `0.5.0`.
- Bump minimum Dart SDK to version 3.8.0.

## 3.17.0

- Add `takeCameraPhoto` method. (#2660)
- Add `pickImageFromGallery` method (#2660)
- Add `pickMultipleImagesFromGallery` (#2660)
- Add `isVirtualDevice` method (#2660)
- Add `getOsVersion` method (#2660)
- Allow passing null to `$.native.getNativeViews()` (#2660)
- Add `$.native.swipeBack()` method (#2608)
- Add `$.native.pullToRefresh()` method (#2665)

## 3.16.0

- Make activity aliases work in PatrolJUnitRunner
- Update test reports to show all exceptions thrown in Flutter. (#2362)
- Bump min Flutter SDK to 3.32.0 (#2649)

## 3.15.2

- Bump `vm_service` dependency to `15.0.0` (#2636)

## 3.15.1

- Fix `$.enterText()` issues (#2570)
- Add `setMockLocation` method. (#2547)
- Bump `custom_lint` to `0.7.0` and `leancode_lint` to `14.3.0`. (#2574)
- Upgrade `http4k` to 5.47.0.0. (#2559)

## 3.14.2

- Make activity aliases work in PatrolJUnitRunner

## 3.14.1

- Bump patrol plugin iOS and macOS deployment targets to 12.0. (#2514)
- Bump Gradle version in the example app so it's possible to build them on the
  latest JDK 23 (#2503)
- Fix `$.native.tap()` not working with `Selector` having `instance` set. (#2501)
- Fix not disposed semantics issue in Flutter 3.29.0 (#2530)

## 3.14.0

- Remove `exception` from `StepEntry`. When it was too long, it caused crash because of badly formed JSON. (#2481)
- Bump `patrol_finders` and `patrol_log` versions.
- Bump compileSdk to 35. (#2488)
- Bump Gradle to 8.9.0. (#2488)
- Make Patrol works with Java 21. (#2488)

## 3.13.2

- Bump `patrol_finders` and `patrol_log` - use version with patched enterText. (#2468)

## 3.13.1

- Remove whitespace replacement on Android test name. (#2437)

## 3.13.0

- Add support for the `patrol_log` package. (#2387)
- Fix tapping on notification on iOS 18. (#2394)
- Fix macos functionality. (#2408)
- Bump `patrol_finders` and enable logging.

This version requires version 3.4.0 of `patrol_cli` package.

## 3.12.0

- Add `clear-permissions` flag on ios commands. (#2367)

This version requires version 3.3.0 of `patrol_cli` package.

## 3.11.2

- Bump min Flutter SDK to 3.24.0 and Dart SDK to 3.5.0 (#2371)

## 3.11.1

- Replace whitespace in test case name in `PatrolJUnitRunner.java`. (#2361)

## 3.11.0

- Add code coverage collection support. (#2294)
- No throw error in `selectFineLocation` when it's already selected. (#2302)
- Add option to select tap location in `enterText` and `enterTextByIndex` (#2312)

This version requires version 3.2.0 of `patrol_cli` package.

## 3.10.0

- Implement `enableBluetooth` and `disableBluetooth` methods for Android > 11. (#2254)
- Implement `enableAirplaneMode` and `disableAirplaneMode` methods for Android. (#2254)
- Implement `enableLocation` and `disableLocation` methods for Android. (#2259)
- Fix opening settings app with clean state on iOS. (#2275)
- Add native skip. (#2278)
- Add `tags` and `exclude-tags`. (#2286)

## 3.9.0

- Add privacy manifest for Apple.
- Disabled use of system proxy in iOS/macOS (could lead to broken tests).
- Fix complete breakage of MacOS automations introduced in #2219.

## 3.8.0

- Add `openUrl(String url)` method, for testing deeplinks. (#2219)
- Add `pressVolumeUp` and `pressVolumeDown()`. (#2223)

## 3.7.3

- Try closing system dialog when disabling wifi on iOS. (#2123)

## 3.7.2

- Bump `test_api` dependency to 0.7.0.
- Bump `patrol_devtools_extension` dependencies.
- Bump min Flutter SDK to 3.22

## 3.7.1

- Revert: Bump `patrol_devtools_extension` dependencies.
- Revert: Bump `test_api` dependency to 0.7.0.

## 3.7.0

- Bump `test_api` dependency to 0.7.0.
- Bump `patrol_devtools_extension` dependencies.
- Support customization of doubleTap delay (Android only). (#2165)

## 3.6.1

- Fix clearing textfield before entering text on iOS (#2158).

## 3.6.0

- Add clearing textfield before entering text on iOS (#2145).
- Added the NativeAutomator2, which allows to interact with native using selectors designated for a specific platform (AndroidSelector and IOSSelector) (#2132).
- Add support for --app-server-port and --test-server-port on Android (#2154).

## 3.5.2

- Fix reporting fail cause to native on ios in release mode (#2114).

## 3.5.1

- Make more `Selector` properties work on iOS (#2030).
- Fix handling denying Android permissions when invoked second time (#2112).

## 3.5.0

- Add optional timeout parameter to native methods (#2042).
- Add `$.native.tapAt()` (#2053)
- Fix `native.enterText` interacting with first EditText regardless of `Selector` passed (Android-only) (#2072)
- Print link to devtools regardless of open-devtools flag (#2076).

## 3.4.0

- Allow for changing the port when running on iOS (#2027).

  To do so, pass `test-server-port` (default 8081) and `app-server-port`
  (default 8082) to Patrol CLI commands (e.g `patrol test`)

- Fix `patrolSetUp()` and `patrolTearDown()` not working in `patrol develop` (#2023).

This version requires version 2.6.0 of `patrol_cli` package.

## 3.3.0

- Enable selecting individual tests with `xcodebuild`'s `-only-testing` option.
  Currently iOS only, does not support macOS (#2001)
- Fix being unable to interact with the running app during testing with a finger
  (#2008)
- Fix non-ASCII characters displaying as gibberish in Patrol's DevTools
  extension (#2010)
- Fix Dart-side crash in test causing test suite to hang on iOS (#2013)

## 3.2.0

- Add support for running patrol tests on macOS (alpha) (#1847)

## 3.1.0

- Implement `patrolSetUp()` and `patrolTearDown()`, which are equivalents of
  vanilla `setUp()` and `tearDown()` but work with Patrol's native automation
  and test bundling feature (#1967) (#1721)

## 3.0.3

- Implement `$.native.swipe()` on iOS (#1927)

## 3.0.2+1

- Add screenshots to `pubspec.yaml` (#1917)

## 3.0.2

- Bump dependencies for Flutter 3.16 and Dart 3.2
- Populate `topics` in pubspec

## 3.0.1

- Fix extension code not being bundled by GitHub Actions workflow (#1902)

## 3.0.0

Give a warm welcome to the new **Patrol DevTools Extension**!

Patrol DevTools extension allows you to explore the native view hierarchy when
developing tests with `patrol develop`. Now you can easily see what Android /
iOS views are currently visible and discover their properties so that they can
be used in native selectors like `$.native.tap()`. You don't have to use any
external tools for that. This is just the beginning, and we plan to add more
features to our extension in the future.

Other changes:

- Bump minimum supported Flutter version to 3.16
- **BREAKING:**
  - Remove `bindingType` parameter from `patrolTest()` function. Now only
    `PatrolBinding` is used and it's automatically initialized (#1882)
  - Remove `nativeAutomation` parameter from `patrolTest()` function. Now it's
    enabled by default (#1882)
  - This release also depends on [patrol_finders
    v2](https://pub.dev/packages/patrol_finders/changelog#200) and includes
    its breaking changes.

- Remove dependency on `integration_test` plugin (#1882)

This version requires version 2.3.0 of `patrol_cli` package.

## 2.3.2

- Add `PatrolFinder.longPress()` (#1825)

## 2.3.1

- Add support for iOS 11 and 12 (#1733)
- Fix build-time and run-time crashes when app doesn't use Kotlin 1.8.x (#1782)

## 2.3.0

- Add support for nested test hierarchies using `group()`s (#1634)
- Replace Protocol Buffers and gRPC with a custom code generation solution that
  is more lightweight (#1681)
- Fix test name label blocking hit testing (#1731)

This version requires version 2.2.0 of `patrol_cli` package.

## 2.2.5

- Fix `grantPermissionOnlyThisTime()` crashing on Android <11 (#1698)

## 2.2.4

- Remove deprecation of `nativeAutomation` and add message about migration to
  `patrol_finders` (#1670)

## 2.2.3

- Make `KeyboardBehavior.alternative` not automatically try to hide the keyboard
  on iOS (#1638)

## 2.2.2

- Fix deprecation message for `andSettle` (settleBehavior -> settlePolicy)
  (#1622)

## 2.2.1

- Fix `appId` parameter missing from `NativeAutomator.waitUntilVisible()`
  (#1611)
- Fix tests crashing by stopping depending on `dart:io` when running with
  `flutter_driver` on the Web (#1578)

## 2.2.0

- Use proper context in `PatrolJUnitRunner` (#1591)
- Make `Selector.instance` work on iOS (#1569)
- Ignore calls to `select[Fine|Coarse]Location()` on iOS < 14 (#1564)
- Add support for `getNativeViews` on iOS (#1553)

## 2.1.0

- Add `$.native.waitUntilVisible()` (#1543)
- Add `KeyboardBehavior` enum to native enterText() methods (#1511)

## 2.0.7

- Add an alternative `BrowserstackPatrolJUnitRunner`, which implements a fix to
  make tests run on BrowserStack (#1402)

## 2.0.6

- Implement `$.native.openQuickSettings()` for iPhones without notch (#1510)

## 2.0.5

- Fix occasional cryptic failures of Gradle builds (#1509)

## 2.0.4

- Fix tests occasionally failing on iOS because of dangling `SemanticsHandle`s
  (#1491)

## 2.0.3

- Remove dependency on `package:http` (#1485)

## 2.0.2

- Fix `enterText()` not working when running with `flutter_driver` on the web
  (#1459)

## 2.0.1

- Fix WebViews on modern Android versions (#1398). See #244 for more details.
- Implement a proper fix for tests failing when using native automation on
  Android + Flutter 3.10 (#1398). This replaces a workaround implemented in
  #1352
- Bump dependencies (#1446)

This version requires version 2.0.1 of `patrol_cli` package.

## 2.0.0

Patrol 2.0 is released!

- Read the changelog and migration guide [here](https://patrol.leancode.co/v2)
- Read the article about how Patrol 2.0 fixes the `integration_test` plugin
  [here](https://leancode.co/blog/patrol-2-0-improved-flutter-ui-testing)

This version requires version 2.0.0 of `patrol_cli` package.

## 1.1.5

- Fix tests failing when using native automation on Android + Flutter 3.10
  (#1352)

## 1.1.4

- Fix build with Android Gradle Plugin v8 (#1276)

## 1.1.3

- Fix `which()` not taking previous finder(s) into account (#1271)

## 1.1.2

- Fix crashing when using Gradle 8 (#1262)

## 1.1.1

- Add support for Flutter 3.10 (#1254)

## 1.1.0

This version marks the official release of Hot Restart. [Learn more
here](https://leancode.co/blog/hot-restart-in-patrol-framework).

## 1.0.9

**This version requires version 1.1.4 of the `patrol_cli` package**

- Rewrite native test reporting (#1178)

## 1.0.8

- Fix App Store warnings about non-public selectors from `patrol.framework`
  (#1096)

## 1.0.7

- Fix `tap()` sometimes not being able to tap on a widget that was previously
  found and scrolled to by `scrollTo()` (#1072)

## 1.0.6

- Add preliminary support for `patrol develop`. Requires version 1.0.6 of
  `patrol_cli`.

## 1.0.5+1

- Update small typo in pub.dev listing (#1034)

## 1.0.5

- Fix build of example app for Android when building on Windows (#998)

## 1.0.4

- Remove unnecessary dependency on `vm_service` (#986)

## 1.0.3

- Fix `PATROL_WAIT` (passed through `--wait` argument to `patrol test`)
  preventing frames from being pumped (#959)
- Fix tapping on notification crashing on iPads (#963)
- Remove no longer functional methods from `PatrolBinding` (#970)

## 1.0.2

- Make `NativeAutomator.enterTextByIndex()` have a default timeout, just like
  `NativeAutomator.enterText()` (#943)

  Documentation of these 2 methods has also been updated to explain the behavior
  in more detail.

- Use automated publishing with GitHub Actions on pub.dev (#953) (#955) (#956)
  (#957)

## 1.0.1

- Fix IndexOutOfBounds exception when waiting for native views on Android (#939)
- Fix `flutter run` not working in example app because of an error in Gradle
  build file (#940)

## 1.0.0

- [Patrol 1.0 is
  released!](https://leancode.co/blog/patrol-1-0-powerful-flutter-ui-testing-framework)

## 0.10.12

- Minor documentation fixes (#912)

## 0.10.11

- Remove unnecessary dependency on `json_serializable` and `json_annotation`
  (#904)

## 0.10.10

- Fix crash `Instrumentation run failed due to Process crashed` on Android
  (#902)

## 0.10.9

- Improve error message when trying to use `NativeAutomator`, but it's not
  initialized (#856)

## 0.10.8

- Add GitHub Actions showing to run Patrol tests natively on both Android and
  iOS (#747, #752)
- Add `PatrolTestRunner` class, which should be used instead of
  `FlutterTestRunner` in `MainActivityTest.java` file (#754)

## 0.10.7

- Strip out code that App Store is angry about by default in release iOS builds
  (#727)

## 0.10.6

- Make it possible to change `LiveTestWidgetsFlutterBindingFramePolicy` in
  `patrolTest()` (#716)

## 0.10.5

- Add support for test label overlay in PatrolBinding (#701)

## 0.10.4

- Migrate to lite Protocol Buffers and gRPC to avoid conflicts with Firebase on
  Android (#688)

## 0.10.3

- Fix Android dependencies leaking into dependent apps (#683)

## 0.10.2

- Fix breaking iOS builds by migrating off `CGVectorMake()`, which is
  unavailable in Swift (#676)

## 0.10.1

- Fix breaking iOS builds by setting minimum iOS version to 13.0 (#674)

## 0.10.0

- Allow for running as native Android/iOS instrumented test (Patrol Next) (#646,
  #671)

## 0.9.1

- Add `NativeAutomator.swipe()` to enable simple swiping (#669)

## 0.9.0

- **Breaking:** Remove `PatrolTester.log()` - it did not fit in there and was
  rarely used (#665)
- **Breaking:** Remove `PatrolTesterConfig.appName` - it's only usage was in
  `PatrolTester.log()`, and since it was removed, this field is removed as well
  (#665)

## 0.8.0

- **Breaking:** Change signature of `PatrolTester.pumpAndSettle()` method to use
  named arguments (#657)
- Fix `PatrolTester.dragUntilVisible()` not calling `first` on its `Finder view`
  parameter (#656)

## 0.7.6

- Make it possible to configure loggers of `NativeAutomator` and `HostAutomator`
  (#644)
- Throw `PatrolFinderException` when `PatrolFinder.text` fails (#644)

## 0.7.5

- Revamp configuration of testers, letting for more granural setup (#640):
  - Rename `PatrolTestConfig` to `PatrolTesterConfig`
  - Introduce `NativeAutomatorConfig`
  - Introduce `HostAutomatorConfig`
- Introduce `HostAutomator.run()` method, which lets you run programs on your
  computer from within your Flutter integration tests (#630)

## 0.7.4

- Fix minor bug with custom binding initialization (#636)

## 0.7.3

- Add `patrolIntegrationDriver`, which extends the default `integrationDriver`
  with cool features like taking screenshots. More features enabled by
  `patrolIntegrationDriver` are coming soon! (#593)
- Warn when package name and bundle identifier is not set in `PatrolTestConfig`
  (#591)

## 0.7.2

- Add `PatrolFinder.which()` (#571)

## 0.7.1

- Add `andSettle` param to `PatrolFinder.scrollTo()` (#501)
- Add more integration tests to the example app (#491)

## 0.7.0

In this release, we've focused on stability, reliability, and reducing
flakiness.

- Add timeouts when interacting with native UI (#437)
- Implement `isPermissionDialogVisible()` method (#448)

## 0.6.12

- Add useBinding flag to `patrolTest` (#419)

## 0.6.11

- **Breaking:** Rename `NativeAutomator.forTest()` constructor to an unnamed
  constructor (#410)
- Add `useBinding` flag to `NativeAutomator` constructor. Defaults to true,
  which means that `PatrolBinding` is initialized during the constructor call
  (#410)
- Fix `timeout` argument to `NativeAutomator` being ignored (#410)

## 0.6.10

- Make `$()` accept a `Widget` as an argument (#402)

## 0.6.9

- Remove the unused `appId` argument from most methods (#399)
- **Breaking:** Rename `getNativeWidgets()` to `getNativeViews()` (#399)

## 0.6.8

- Fix handling permission prompts now working in some edge cases (#383)

## 0.6.7+1

- Fix package score on pub.dev (#375)

## 0.6.7

- Implement enabling and disabling cellular on iOS (#371)

## 0.6.6

- Make `openApp()` open the app under test when no `appId` is passed (#338)
- Implement `enableWifi()`, `disableWifi()`, and `openRecentApps()` on iOS
  (#338)
- Completely rewrite communication with native automation servers (#338)

## 0.6.5

- Implement enabling and disabling dark mode on iOS (#345)

## 0.6.4+1

- Fix spelling of "cellular" (was "celluar") (#336)
- Fix a typo in docs (#337)
- Fix README and docs mentioning the removed `Patrol` class (#349)

## 0.6.4

- A bunch of post-release fixes (#330)

## 0.6.3

- Stop re-exporting `package:flutter_test` (#308)

## 0.6.2

- Don't require `host` and `port` to be defined in `patrol.toml` or passed in as
  command-line arguments (#301)
- Rename `Patrol` to `NativeAutomator` and embed it in `PatrolTester` (#297)
- Print cleaner, more readable logs when native action fails (#295)

## 0.6.1

- Fix handling native permission request dialogs on older Android versions
  (#260)
- Populate `homepage` field in `pubspec.yaml` (#254)

## 0.6.0

- **Rename to patrol** (#258)
- Remove `sleep` from `MaestroTestConfig`. Use the new `--wait` argument
  available in the CLI (#251)

## 0.5.5

- Bring more functionality to iOS (#246)
  - Implement native `tap()`, `enterText()`, and `handlePermission()` methods on
    iOS
  - `Maestro.forTest()`: add optional `packageName` and `bundleId` arguments

## 0.5.4

- Add support for handling native permission request dialogs on Android (#232)
- Attempt to fix a weird issue with scroll not working in some rare cases (#237)
- Re-export `package:flutter_test`

## 0.5.3

- Make `MaestroFinder.text` getter more robust

## 0.5.2

- Fix a problem with `StateError` being thrown when
  MaestroTester.dragUntilVisible found more than 1 finder after dragging to it
  (#228)

## 0.5.1

- Some fixes to the scrolling and dragging

## 0.5.0+1

- Set minimum Dart version to 2.17 (#224)

## 0.5.0

- Revamp scrolling and dragging (#217)
  - New `MaestroTester.dragUntilExists()`
  - Fixed `MaestroTester.dragUntilVisible()`'s behavior
  - New `MaestroTester.scrollUntilExists` method
  - New `MaestroTester.scrollUntilVisible` method
  - `MaestroFinder.dragTo` was renamed to `MaestroFinder.scrollTo` and now also
    scrolls to widgets that are not yet built (e.g in a lazily-built `ListView`)

- Allow for more fine-grained control over timeouts (#191)
  - `settleTimeout`, which is used for `MaestroTester.pumpAndSettle` (which
    forwards it to `WidgetTester.pumpAndSettle`)
  - `existsTimeout`, which is used for `MaestroFinder.waitUntilExists`
  - `visibleTimeout` (previously `findTimeout`), which is used by
    `MaestroFinder.waitUntilVisible` (which is then used internally by
    `MaestroFinder.tap()` and `MaestroFinder.enterText()`.

## 0.4.6

- Downgrade `package:freezed` to v1 beacuse customer project is not able to
  update to v2

## 0.4.5

- Create `MaestroTestConfig` class which is accepted by `maestroTest` function.
  Use it to share common configuration across all tests
- Upgrade `package:freezed` to v2. Dependent projects should also make this
  change

## 0.4.4

`MaestroFinder`:

- Rename `visible` method to `waitUntilVisible`
- Add `waitUntilExists` method
- Add `exists` getter
- Add `visible` getter

## 0.4.3

- Add `MaestroFinder.dragTo`
- Remove unused `MaestroTester.drag` and `MaestroTester.dragFrom`

## 0.4.2

- Convert `MaestroFinder.visible` getter to a method, which now also takes a
  timeout
- Rename `MAESTRO_ARTIFACT_PATH` environment variable to `MAESTRO_CACHE
- Fix `MaestroTester.dragUntilVisible` not waiting for the scrollable to appear
- Fix `MaestroFinder.allCandidates` returning incorrect results

## 0.4.1

- Throw `MaestroFinderFoundNothingException` when [MaestroFinder.visible]
  doesn't find any widget during [MaestroTester.findTimeout]

## 0.4.0

`MaestroFinder`:

- Now `tap()` and `enterText()` wait for the widget to become visible. The
  timeout can be configured by setting `findTimeout` in `maestroTest()`
- Remove `index` parameter from `tap()` and `enterText()`. The new way to select
  the widget to be tapped is to use `at()` before tapping. Same goes for
  entering text
- Add `bool andSettle` parameter to `maestroTest` function. This lets you
  globally configure whether to call `pumpAndSettle` after actions such as
  `tap()` or `enterText()`
- Refactor `MaestroTester.dragUntilVisible` to be simpler to use
- Rename `withDescendant()` to `containing()`

Native:

- Make `Maestro.openNotifications()` and `Maestro.openQuickSettings()` more
  robust

## 0.3.3

- Make it possible to pass Flutter's `Finder` to `$`
- Make `MaestroFinder.first`, `MaestroFinder.last`, `MaestroFinder.at()` return
  `MaestroFinder`, not `Finder`

## 0.3.2

- Improve selector engine:
  - Make it possible to pass a `Key` as `matching` to
    `MaestroTester.call(dynamic matching)` and `MaestroFinder.$(dynamic
matching)`

- Add `sleep` parameter for `maestroTest` method
- Make `WidgetTester`'s forwarded methods in `MaestroTester` accept less
  arguments
- Add more in-code documentation

## 0.3.1

- Improve selector engine:
  - Make it possible to pass a `MaestroFinder` as `matching` to
    `MaestroTester.call(dynamic matching)` and `MaestroFinder.$(dynamic
matching)`
  - Fix a bug which caused chaining `MaestroFinder`s (e.g
    `$(Scaffold).$(Container).$(#someText)`) to not work.

- Add more in-code documentation and improve README

## 0.3.0

- Add selector engine

## 0.2.0

- Introduce `Selector` class, which can be passed into `Maestro.tap(selector)`.
- Add more platform functionality:
  - `Maestro.enableWifi()` and `Maestro.disableWifi()`
  - `Maestro.enableCellular()` and `Maestro.disableCellular()`
  - `Maestro.enableDarkMode()` and `Maestro.disableDarkMode()`
  - `Maestro.getNotifications()`, `Maestro.getFirstNotification()`, and
    `Maestro.tapOnNotification(int index)`

- Make `Maestro.forTest()` automatically call
  `IntegrationTestWidgetsFlutterBinding.ensureInitialized()`
- Fix many smaller issues

## 0.1.4

- Allow for running on many devices simultaneously
- Rename class `Automator` to `Maestro`
- Simpified test-side initialization. Now all you need is `Maestro.forTest()`
- Simpified driver-side initialization. Now all you need is
  `Maestro.forDriver()`

## 0.1.3

- Add support for enabling/disabling Bluetooth

## 0.1.2

- Be more noisy when an error occurs

## 0.1.1

- Fix minor logging bug

## 0.1.0

- Add basic means of controlling platform-native Widgets (`TextView`,
  `EditText`, and `Button` on Android). This also applies to WebView.
- Add enabling and disabling of Wi-Fi, Cellular, and Night Mode
- Improve stability

## 0.0.6

- Set minimum Dart version to 2.16
- Fix links to `package:leancode_lint` in README

## 0.0.5

- Update broken link in README.

## 0.0.4

- Update README

## 0.0.3

- Rename from `maestro` to `maestro_test`

## 0.0.2

- Split `maestro` and `maestro_cli` into separate packages

## 0.0.1

- Initial version
