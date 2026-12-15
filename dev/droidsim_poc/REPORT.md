# Patrol on droidsim: POC report

Date: 2026-12-15. Branch: `poc/droidsim`. Internal, throwaway POC.

## Verdict

Patrol tests run on droidsim after a small POC patch, including part of the
native automation. It is worth a time-boxed follow-up, not a product feature yet.

- What it gives: the same test set finishes about 3x faster on 4 droidsim
  instances than on one emulator, using less than half the memory of that one
  emulator. One instance needs about 0.5 GB instead of 4.2 GB.
- What it costs: release (AOT) builds only, about half of the `e2e_app` suite
  (everything that leaves the app fails), and a 2 to 4 percent hang rate.
- One instance alone is only about 1.25x faster than the emulator. The win is
  memory and cheap parallelism, not raw speed.
- droidsim is version 0.1.0, behind `ANDROID_CLI_APKSIM=1`, not announced by
  Google. Everything below can change with the next `android update`.

## Setup that was measured

- MacBook, Apple M3, 16 GB RAM, 8 cores. The machine was under memory pressure
  from other apps the whole time (about 19 GB of swap in use), so absolute
  times are pessimistic for both sides.
- Android CLI 1.1.17205650, droidsim 0.1.0 (Android 17, API 37).
- Flutter 3.47.6. `dev/e2e_app`, release build.
- Emulator: `Pixel_9_Pro_XL` AVD, API 36, arm64, started headless and read-only
  from its snapshot.

## Numbers

Identical test set on both sides: the 26 test files whose tests pass on both
(54 to 56 tests; the count differs by two skipped tests).

| | Emulator, 1 device | droidsim, 1 instance | droidsim, 4 instances |
|---|---|---|---|
| Execution time | 372.7 s | 299.4 s | 120.7 s |
| Passed | 52 | 49 | 48 |
| Failed | 0 | 3 | 4 |
| Peak memory (RSS) | 4.24 GB | 0.49 GB | 1.66 GB |
| Time to ready | 3 s (snapshot) | about 1 s | about 1 s |

- Emulator: stock `patrol test --release`, orchestrator, `clearPackageData`.
  372.7 s is the CLI's execution time, the Gradle build (12 s) is not in it.
- droidsim: `dev/droidsim_poc/droidsim_runner.dart`, one `am instrument` per
  test, includes installing both APKs (4 s) and listing tests (1 to 2 s).
- Not like-for-like: droidsim does not clear app data between tests, the
  emulator run does. The emulator had no window, droidsim ran headless.
- The droidsim failures: `android_app_test taps around` (2 copies, a real
  failure) plus hangs that hit the 60 s timeout, a different test each run
  (1 of 56, then 2 of 56). Without the hangs one instance would be about 245 s.
- Median passing test on droidsim: 4.9 s wall, of which about 1 s is process
  start. Test bodies themselves are not faster than on the emulator.

Full Android suite (71 files, `web/`, `macos/` and one broken file left out):

| | Emulator | droidsim, 1 instance | droidsim, 4 instances |
|---|---|---|---|
| Passed | 89 | 53 | 53 |
| Failed | 14 | 50 | 50 |
| Skipped | 5 | 9 | 9 |
| Time | 27 min 30 s | 14 min 10 s | 3 min 46 s |
| Peak memory | 3.9 GB | not sampled | 2.0 GB |

The 1 and 4 instance runs gave identical results for all 112 tests. Times in
this table are not comparable as a speedup: the two sides fail different tests,
and failing tests run into timeouts.

## What works

- Flutter release builds render (Impeller on OpenGL ES through ANGLE on Metal).
  droidsim on macOS loads the `arm64-v8a` libraries.
- `adb` endpoint: `install`, `pm list instrumentation`, `am instrument`.
- `PatrolJUnitRunner`, test discovery, `patrolSetUp`, finders, `tap`,
  `enterText`, keyboard enter, pull to refresh, deep link into the app.
- UiAutomator initializes. `pressHome`, `openApp`, native `tap` and `enterText`
  on the app's own views, native pull to refresh, volume keys.
- Several instances at once on one machine.

## What does not work

- Debug builds. The Dart VM in JIT mode aborts with
  `mmap failed: 13 (Permission denied)`. So no `patrol develop`, no hot restart.
  Profile builds crash with SIGSEGV. Only release works.
- Anything outside the app process: Settings, Maps, browser, external links,
  notification shade, quick settings (17 of the 37 emulator-only passes).
- Permission dialogs: permissions are granted up front, so tests that expect a
  dialog fail, and `permissions_location_test` passes on droidsim while it
  fails on the emulator.
- Camera and gallery pickers, mock location, location and airplane mode
  toggles, WebView content.
- `service_wifi`, `service_bluetooth`, `service_cellular` and `service_dark_mode`
  pass, but these tests assert nothing after toggling. Whether the toggle does
  anything on droidsim was not checked.
- The orchestrator (a second APK and process) cannot run.
- `adb logcat` returns nothing for an instrumented run, and `adb shell
  am instrument` gives no diagnostics. `android apksim -- am instrument` with
  `ANDROID_LOG_TAGS='*:i'` does.

## The blocker that needed code

Patrol's Dart and native halves talk over two localhost HTTP servers. On
droidsim both directions fail when the response is read:

- Dart client to the native server (ktor): `HttpException: Read failed`. The
  server handled the request, and `curl` from the host gets `200`.
- Native client to the Dart server (shelf): `EOFException: the server
  prematurely closed the connection`.

A plain Dart `HttpClient` GET against a Python server on the host works, so
this is specific to how these two servers close or frame the response under
droidsim's syscall layer. The cause was not isolated further.

Also: droidsim has no network namespace. Ports are host ports, so two
instances cannot both bind 8081 and 8082.

## Hacks in this branch

1. `dev/e2e_app/android/app/build.gradle.kts`: release lint check off (the
   `MockLocation` manifest entry fails `lintVitalRelease`), `testBuildType` and
   `releaseImplementation(project(":patrol"))` behind
   `PATROL_TEST_BUILD_TYPE=release`. The last two are the documented release
   setup, not droidsim specific.
2. `dev/e2e_app` `MainActivity`: registers `PatrolPlugin` by reflection,
   because release builds leave `dev_dependencies` plugins unregistered.
3. `packages/patrol/lib/src/platform/droidsim_poc_client.dart`: Dart to native
   requests go over the plugin channel, sent with
   `PlatformDispatcher.sendPlatformMessage` because the first request happens
   before the binding exists. Enabled by `--dart-define=PATROL_DROIDSIM=true`.
4. `PatrolPlugin.kt`: serves those requests by calling the http4k handler in
   process, and exposes `callAppService` for the other direction.
   `PatrolAppServiceClient.kt` uses it when `Build.HARDWARE == "droidsim"`.
5. `PatrolServer.kt` and `patrol_app_service_io.dart`: no port is bound on
   droidsim, which is what makes parallel instances possible.
6. `dev/droidsim_poc/droidsim_runner.dart`: lists tests with `-e log true`,
   then one `am instrument -e class ...` per test, spread over N instances. No
   orchestrator, no `clearPackageData`.

7. `Automator.kt`: with `-e droidsimFrames true` a thread saves
   `UiAutomation.takeScreenshot()` frames to the instance's `sdcard/frames`.
   Used only to record the demo video (`--frames` in the runner), because
   droidsim exposes no control socket during an instrumented run and this
   session had no screen recording permission.

Left out of the bundle: `patrol_test/volume_test.dart` (its tag `'ios '` has a
trailing space, which throws while the bundle registers tests; unrelated bug).

Not run: `dart analyze` for `packages/patrol`. `pub get` does not resolve
there with the installed SDKs (`leancode_lint` constraint). The changed Dart
code compiles in the AOT build, and `dart format` passes.

## How to reproduce

```bash
export PATH="$HOME/.local/bin:$PATH"   # Android CLI from dl.google.com
cd dev/e2e_app
PATROL_TEST_BUILD_TYPE=release dart run ../../packages/patrol_cli/bin/main.dart \
  build android --release --dart-define=PATROL_DROIDSIM=true \
  -t patrol_test/example_test.dart
cd ../..
dart run dev/droidsim_poc/droidsim_runner.dart \
  --app dev/e2e_app/build/app/outputs/apk/release/app-release.apk \
  --test dev/e2e_app/build/app/outputs/apk/androidTest/release/app-release-androidTest.apk \
  --package pl.leancode.patrol.e2e_app --shards 4
```

## Demo video

`dev/droidsim_poc/patrol-on-droidsim.mp4` (not committed), 44.7 s, 16:9.
Project: `~/Projects/patrol-droidsim-video`.

- The four screens are real frames from four droidsim instances running 22
  tests (21 passed, 1 skipped) in 25.9 s, played at 1x. The terminal lines are
  the runner's real output at their real timestamps.
- Frame dumping was on for that run, so it is footage, not a benchmark. The
  numbers on the comparison card come from the runs in the table above.
- No voice-over or music. Not reviewed by a human yet.

## Recommendation

Explore, in a time box, and wait with product work until Google announces
droidsim or at least documents it.

- Good fit: a fast PR gate for widget level flows on a plain macOS arm64 or
  Linux x86_64 runner, no KVM, several shards on one machine.
- Bad fit: anything Patrol is chosen for over `integration_test` (system UI,
  permissions, notifications, WebView). Those stay on emulators and devices.
- Marketing: "Patrol tests on droidsim, 4 shards on a laptop" is true today
  and can be shown, with the limits stated.

Cost of a real integration, with an agent: about 5 days of human attention.
Where the time goes: deciding whether the channel transport becomes a
supported option or stays droidsim only (1 day), `patrol test` support in the
CLI with device detection, release build wiring, a runner without the
orchestrator, sharding and reporting (2 days), per test data isolation and the
hang rate (1 day), CI recipe and docs (1 day). The Linux x86_64 host was not
tested and may add to this.

Worth sending to the droidsim team: the two socket failures above and the JIT
`mmap` failure, each with the small repro from this POC.
