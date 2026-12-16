# Patrol on droidsim: what had to change

Start here if you pick this POC up. Measurements and the verdict are in
[REPORT.md](REPORT.md). This file is the list of changes and the traps.

droidsim (`android apksim`) runs one Android app as a host process: the real
Android 17 framework on a host build of ART, no VM, no emulator. It is
experimental, version 0.1.0, behind `ANDROID_CLI_APKSIM=1`.

## Run it

```bash
# 1. Android CLI (Google's, signed by Google LLC). Puts `android` in ~/.local/bin.
mkdir -p ~/.local/bin
curl -fsSL https://dl.google.com/android/cli/latest/darwin_arm64/android -o ~/.local/bin/android
chmod +x ~/.local/bin/android
export PATH="$HOME/.local/bin:$PATH"

# 2. Build app and test APKs. Release only, see "Traps".
cd dev/e2e_app
PATROL_TEST_BUILD_TYPE=release dart run ../../packages/patrol_cli/bin/main.dart \
  build android --release --dart-define=PATROL_DROIDSIM=true \
  -t patrol_test/example_test.dart

# 3. Run, 4 instances in parallel.
cd ../..
dart run dev/droidsim_poc/droidsim_runner.dart \
  --app dev/e2e_app/build/app/outputs/apk/release/app-release.apk \
  --test dev/e2e_app/build/app/outputs/apk/androidTest/release/app-release-androidTest.apk \
  --package pl.leancode.patrol.e2e_app --shards 4
```

Mind `which android`: the old SDK `tools/android` script has the same name.
Flutter 3.47.6 was used; `e2e_app` does not resolve on 3.44.

## Changes in `packages/patrol`

Patrol's Dart half and native half talk over two localhost HTTP servers. On
droidsim the request arrives and is handled, then reading the response fails,
in both directions. So both directions move to the plugin's platform channel
(`pl.leancode.patrol/main`). HTTP stays the default everywhere else.

| File | Change | Why |
|---|---|---|
| `lib/src/platform/droidsim_poc_client.dart` (new) | `DroidsimPocClient`, an `http.BaseClient` that sends each request as a platform message. `createNativeHttpClient()` picks it when built with `--dart-define=PATROL_DROIDSIM=true`. | Dart to native: `HttpException: Read failed` on every response from the ktor server. |
| `lib/src/platform/android/android_automator_native.dart`, `lib/src/platform/mobile/mobile_automator_native.dart` | `http.Client()` replaced by `createNativeHttpClient()`. | Both automator clients use the transport above. |
| `lib/src/platform/mobile/patrol_app_service_io.dart` | On droidsim, registers a channel handler that feeds the shelf pipeline and returns, without binding a port. | Native to Dart: `EOFException: the server prematurely closed the connection`. |
| `android/.../PatrolPlugin.kt` | Handles `request` by calling the http4k handler in process. Adds `callAppService()` (blocking call into Dart) and `isDroidsim` (`Build.HARDWARE == "droidsim"`). | The native end of both directions. |
| `android/.../PatrolServer.kt` | Exposes the route handler as `PatrolServer.handler`. On droidsim it does not start the ktor server. | droidsim has no network namespace: ports are host ports, so a bound 8081 blocks every other instance. |
| `android/.../PatrolAppServiceClient.kt` | `listDartTests` and `runDartTest` go through `PatrolPlugin.callAppService()` on droidsim. | Same as above, other direction. |
| `android/.../Automator.kt` | `-e droidsimFrames true` dumps screenshots to the instance's `sdcard/frames`. | Demo video only. Delete it for anything real. |

Two details that cost time:

- The first native request (`initialize`) is sent before the Flutter binding
  exists, so `MethodChannel` throws a null check in release. The client uses
  `PlatformDispatcher.sendPlatformMessage` directly.
- `UiAutomation` and `UiDevice` work on droidsim as they are. No change needed.

## Changes in `dev/e2e_app`

| File | Change | Why |
|---|---|---|
| `android/app/build.gradle.kts` | `testBuildType` and `releaseImplementation(project(":patrol"))` behind `PATROL_TEST_BUILD_TYPE=release`. | Documented release mode setup. Without it there is no `assembleReleaseAndroidTest`, or the test sources do not compile. |
| `android/app/build.gradle.kts` | `lint { checkReleaseBuilds = false }` | `lintVitalRelease` fails on the `MockLocation` manifest entry. |
| `MainActivity.kt` | Registers `PatrolPlugin` by reflection. | Release builds leave `dev_dependencies` plugins out of `GeneratedPluginRegistrant`, so the channel has no native end. |

Any app tested this way needs the same three things.

## The runner

`droidsim_runner.dart` replaces `patrol test` for this POC:

1. Installs both APKs into N instances (`android apksim -- install --instance patrol-N`).
2. Lists tests with `am instrument -e log true`.
3. Runs each test in its own `am instrument -e class 'Class#runDartTest[name]'`,
   pulling from a shared queue.

There is no orchestrator (a second APK and process cannot run on droidsim) and
no `clearPackageData`. Running several tests in one instrumentation fails with
`Bad state: Future already completed`, which is why it is one process per test.

## Traps

- **Release only.** Debug aborts in the Dart VM (`mmap failed: 13`, no JIT
  memory on macOS). Profile crashes with SIGSEGV.
- **No logs through adb.** `adb logcat` is empty and `adb shell am instrument`
  hangs silently. Use `ANDROID_LOG_TAGS='*:i' android apksim -- am --instance X
  instrument -w -r --timeout 60 <pkg>.test/pl.leancode.patrol.PatrolJUnitRunner`.
- **A hung run keeps its ports.** Before the channel transport, a stuck
  instrumentation held `*:8081` and the next one died with `BindException`.
  `pkill -f apksim_engine` clears it.
- **`droidsim screenshot` and `ctl` do not work during instrumentation.** There
  is no control socket for an instrumented run.
- **Test bundle must be Android only.** Leave out `patrol_test/web` and
  `patrol_test/macos`. `patrol_test/volume_test.dart` has the tag `'ios '` with
  a trailing space, which throws while tests register and takes the whole
  bundle down.
- **Memory.** On a 16 GB Mac, emulator plus Gradle daemons plus droidsim pushed
  swap to 20 GB and filled the disk. Stop the emulator before long runs.

## Before this could ship

- Decide whether the channel transport becomes a supported option or stays
  droidsim only. The `--dart-define` switch and the `Build.HARDWARE` check are
  two separate switches today and must agree.
- `patrol test` support in `patrol_cli`: device detection, release wiring, a
  runner without the orchestrator, sharding, the usual report.
- Per test data isolation (`--fresh` exists on `droidsim run`, not tried with
  `am instrument`).
- The 2 to 4 percent of tests that hang until the timeout.
- Linux x86_64 host, not tested.
- `dart analyze` for `packages/patrol` was not run: `pub get` did not resolve
  there with the SDKs on the POC machine.
