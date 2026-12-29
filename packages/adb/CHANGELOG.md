## Unreleased

- `Adb.uninstall` gains an optional `timeout`. When it elapses, the `adb` process is killed and
  `AdbTimeout` is thrown, instead of leaving a stalled `adb uninstall` running after the caller
  stopped waiting. (#3458)
- Replace `custom_lint` with `leancode_lint` 28, which runs as an analyzer plugin, and fix the new lint warnings. No behavior changes. (#3523)

## 0.6.2

- Waiting for the ADB server or a device's package and activity services gives up after 2 minutes
  with an `AdbTimeout`. `Adb(readyTimeout: ...)` sets a different limit. (#3424)

## 0.6.1

- Add `pull` and `remove` methods to `Adb`, so callers use one place for adb resolution and device handling instead of raw `adb` invocations. (#3222)

## 0.6.0

- Bump `custom_lint` to `0.7.0` and `leancode_lint` to `14.3.0`. (#2574)
- Bump `leancode_lint` to `17.0.0`. (#2687)
- Bump minimum Dart SDK to version 3.8.0 (#2687)

## 0.5.0

- Add `logcat` method to `Adb` (#2387)

## 0.4.1

- Bump minimum Dart SDK to version 3.5.0 (#2371)

## 0.4.0

- Add `getForwardedPorts` method to `Adb` (#2332)
- Bump minimum Dart SDK to version 3.3.0-0 (#1917)

## 0.3.0

- Clean up (#1903)
  - Bump minimum Dart SDK version to 3.1.0
  - Remove `mocktail` from `dependecnies`
  - Update `issue_tracker` and `repository` fields in pubspec

## 0.2.5

- Throw an exception if `adb` executable is not present in $PATH (#1118)

## 0.2.4+2

- Fix publish workflow (#955) (#956)

## 0.2.4+1

- Use automated publishing with GitHub Actions on pub.dev (#953)

## 0.2.4

- Wait for the `activity` service before installing, uninstalling, and
  instrumenting (#616)

## 0.2.3

- Fix infinite waiting for `package` service when more than a single device
  device is attached (#553)

## 0.2.2

- Wait for the `package` service before installing, uninstalling, and
  instrumenting (#539)

## 0.2.1+2

- Fix broken changelog display (#294)

## 0.2.1+1

- Populate `homepage` field in `pubspec.yaml` (#254)

## 0.2.1

- Populate missing fields in `pubspec.yaml`, improve README (#254)

## 0.2.0

- `Adb.instrument` now returns a `Process`

## 0.1.6

- Return a cancel function from `Adb.forwardPorts` method

## 0.1.5

- Remove `Adb.forceInstallApk` because it was too high level and flaky

## 0.1.4

- Fix `AdbInstallFailedUpdateIncompatible.fromStdErr` not parsing the error
  message correctly

## 0.1.3

- Always ensure that `adb` dameon is running

## 0.1.2

- Move `adb start-server` to `Adb.init` method

## 0.1.1

- Ensure that `adbd` is running in `Adb` constructor

## 0.1.0

- Make API a bit more object-oriented to enable testing
- Add support for `adb devices`

## 0.0.4

- Fix wrong order of arguments for `instrument()`

## 0.0.3

- Make it possible to pass arguments to `instrument()` method

## 0.0.2

- Fix bugs that arose during migration

## 0.0.2

- Initial release. Move code from `package:maestro_cli`
