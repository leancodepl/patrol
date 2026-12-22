import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:patrol_cli/src/analytics/analytics.dart';
import 'package:patrol_cli/src/android/android_test_backend.dart';
import 'package:patrol_cli/src/android/android_test_layout.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/extensions/core.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/base/process.dart';
import 'package:patrol_cli/src/commands/dart_define_utils.dart';
import 'package:patrol_cli/src/commands/develop_options.dart';
import 'package:patrol_cli/src/compatibility_checker/compatibility_checker.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/crossplatform/flutter_tool.dart';
import 'package:patrol_cli/src/crossplatform/flutter_version_at_least.dart';
import 'package:patrol_cli/src/crossplatform/restart_failure.dart';
import 'package:patrol_cli/src/crossplatform/test_discovery_mode.dart';
import 'package:patrol_cli/src/crossplatform/video_recording_config.dart';
import 'package:patrol_cli/src/dart_defines_reader.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/linux/linux_test_backend.dart';
import 'package:patrol_cli/src/macos/macos_test_backend.dart' hide BuildMode;
import 'package:patrol_cli/src/pubspec_reader.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:patrol_cli/src/test_bundler.dart';
import 'package:patrol_cli/src/test_finder.dart';
import 'package:patrol_cli/src/web/web_test_backend.dart';
import 'package:patrol_log/patrol_log.dart';

export 'package:patrol_cli/src/crossplatform/restart_failure.dart';

// TODO: Drop this gate once patrol's pubspec requires Flutter 3.47.0,
// which makes it unreachable.
const _minWebDevelopFlutter = '3.47.0';

/// Whether [flutterVersion] carries flutter/flutter#183838 (see
/// [flutterVersionAtLeast] for prereleases and unknown versions).
@visibleForTesting
bool supportsWebHotRestart(String flutterVersion) =>
    flutterVersionAtLeast(flutterVersion, _minWebDevelopFlutter);

/// Result of a completed test execution within a develop session.
class TestCompletionResult {
  const TestCompletionResult({required this.success, this.error});

  /// Whether the test backend exited successfully (exit code 0).
  final bool success;

  /// The error if the test backend failed, or `null` on success.
  final Object? error;
}

/// Whether `flutter attach` should connect to the Dart VM service URL read from
/// the device logs instead of relying on its own discovery.
///
/// xcodebuild launches the app, so discovery is unreliable on the iOS
/// simulator; physical iOS devices keep discovery. macOS always uses the URL,
/// Android, web, and Windows use discovery. Linux develop runs `flutter run`
/// instead of attaching.
@visibleForTesting
bool shouldAttachUsingUrl(Device device) => switch (device.targetPlatform) {
  TargetPlatform.macOS => true,
  TargetPlatform.iOS => !device.real,
  TargetPlatform.android ||
  TargetPlatform.web ||
  TargetPlatform.windows ||
  TargetPlatform.linux => false,
};

/// Orchestrates a patrol develop session.
///
/// This service contains the core logic previously in [DevelopCommand.run()],
/// extracted so it can be called from both the CLI and the MCP server.

class DevelopService {
  DevelopService({
    required this._deviceFinder,
    required this._testFinderFactory,
    required this._testBundler,
    required this._dartDefinesReader,
    required this._compatibilityChecker,
    required this._pubspecReader,
    required this._androidTestBackend,
    required this._iosTestBackend,
    required this._macosTestBackend,
    required this._webTestBackend,
    required this._linuxTestBackend,
    required this._flutterTool,
    required this._logger,
    required this._stdin,
    this.onTestsCompleted,
    this.onLogEntry,
  });

  /// Optional callback invoked when the test backend process finishes,
  /// before [run] itself returns. This allows callers (e.g. MCP) to react
  /// to test completion without waiting for the full develop session
  /// (including flutter attach) to tear down.
  final void Function(TestCompletionResult result)? onTestsCompleted;
  final void Function(Entry entry)? onLogEntry;

  final DeviceFinder _deviceFinder;
  final TestFinderFactory _testFinderFactory;
  final TestBundler _testBundler;
  final DartDefinesReader _dartDefinesReader;
  final CompatibilityChecker _compatibilityChecker;
  final PubspecReader _pubspecReader;
  final AndroidTestBackend _androidTestBackend;
  final IOSTestBackend _iosTestBackend;
  final MacOSTestBackend _macosTestBackend;
  final WebTestBackend _webTestBackend;
  final LinuxTestBackend _linuxTestBackend;
  final FlutterTool _flutterTool;
  final Logger _logger;
  final Stream<List<int>> _stdin;

  Device? _device;

  /// What [restartInto] needs from the running session; set by [run] once it
  /// generated the bundle.
  ({String testDirectory, String testFileSuffix})? _bundleTarget;

  /// The test file the session runs; set by [run] and by a [restartInto] that
  /// succeeded.
  String? _currentTestFile;

  /// The target of the [restartInto] that is running.
  String? _switchingTo;

  /// The dart-defines the running `flutter attach` compiles with; set by [run]
  /// and by a [restartInto] that replaced `flutter attach`.
  Map<String, String> _attachDartDefines = const {};

  /// The dart-defines of [_attachDartDefines] that patrol sets itself; set by
  /// [run].
  Set<String> _internalDartDefineKeys = const {};

  /// The entrypoint the session compiles; set by [run].
  String _entrypointPath = '';

  /// Whether [dartDefines] would change what the session compiles with, which
  /// takes a new `flutter attach` instead of a plain hot restart.
  bool changesDartDefines(Map<String, String> dartDefines) => dartDefines
      .entries
      .any((define) => _attachDartDefines[define.key] != define.value);

  /// While false, log entries are not passed to [onLogEntry]: they belong to
  /// the program a hot restart is replacing.
  var _acceptLogEntries = true;

  void _onBackendLogEntry(Entry entry) {
    if (_acceptLogEntries) {
      onLogEntry?.call(entry);
    }
  }

  /// The device discovered during the last [run] call.
  Device? get device => _device;

  /// The Chrome debugger port used by the web develop session.
  String? get webDebuggerPort => _webTestBackend.debuggerPort;

  /// The Chrome tab the web develop session's app runs in.
  String? get webAppPageId => _webTestBackend.appPageId;

  /// Fails fast when the SDK predates flutter/flutter#183838. Without it a web
  /// Hot Restart reports success and keeps serving the previous test bundle.
  void _assertWebHotRestartSupported(FlutterCommand flutterCommand) {
    final String version;
    try {
      version = FlutterVersion.fromCLI(flutterCommand).version;
    } on Object catch (err) {
      _logger.detail('Could not read the Flutter version: $err');
      return;
    }

    if (!supportsWebHotRestart(version)) {
      throwToolExit(
        'patrol develop on web requires Flutter $_minWebDevelopFlutter or '
        'newer, but found $version.\n'
        'Older SDKs report a successful Hot Restart and keep serving the '
        'previous test bundle, so your changes would silently do nothing.\n'
        'patrol runs the `flutter` on PATH. If your project pins a newer SDK, '
        'point patrol at it with --flutter-command, '
        'e.g. --flutter-command "fvm flutter".',
      );
    }
  }

  /// Completes once the session will act on a hot restart. A web session is
  /// driven by its own `flutter run`, the others by `flutter attach`, which
  /// fails this with a [ToolExit] naming why it exited. Only the session's own
  /// one ever completes, and callers ask before [run] has picked the device.
  Future<void> get hotRestartReady {
    // Checked first: an attach that died after attaching has already completed
    // its readiness, which would win the race below.
    if (_flutterTool.attachFailure case final failure?) {
      return Future.error(ToolExit(failure));
    }
    return Future.any([
      _webTestBackend.hotRestartReady,
      _flutterTool.hotRestartReady,
      _flutterTool.attachFailed.then<void>((reason) => throw ToolExit(reason)),
    ]);
  }

  /// Hot-restarts the running session into the test file [target] resolves
  /// to. The native app does not depend on the test file, so no build runs.
  ///
  /// [dartDefines] are set on top of the session's own. A value that changes
  /// what the session compiles with replaces its `flutter attach`, which keeps
  /// them for later restarts too; defines read by native code still need a
  /// new build.
  ///
  /// Returns null once the app runs the new test. Otherwise returns why it
  /// does not; the session then keeps running the previous test, and the
  /// bundle is restored so a later restart reruns it. A switch that is still
  /// running refuses another one. A switch that outlives [timeout] stays in
  /// flight: [RestartFailure.settled] reports how it ends, and its bookkeeping
  /// happens then.
  Future<RestartFailure?> restartInto(
    String target, {
    Map<String, String> dartDefines = const {},
    Duration timeout = const Duration(minutes: 2),
  }) async {
    if (_switchingTo case final other?) {
      return RestartFailure(
        'The hot restart into $other is still running. Wait for it to end, '
        'then switch again.',
        kind: RestartFailureKind.busy,
      );
    }
    final bundleTarget = _bundleTarget;
    if (bundleTarget == null) {
      return const RestartFailure(
        'This develop session runs a bundle it did not generate '
        '(--no-generate-bundle), so it cannot switch test files. Quit and '
        'start a session for the other file.',
        kind: RestartFailureKind.refused,
      );
    }
    final isWeb = _device?.targetPlatform == TargetPlatform.web;

    final patrolOwned = dartDefines.keys.where(
      _internalDartDefineKeys.contains,
    );
    if (patrolOwned.isNotEmpty) {
      return RestartFailure(
        'patrol sets ${patrolOwned.join(', ')} itself; leave '
        '${patrolOwned.length == 1 ? 'it' : 'them'} out of dartDefines.',
        kind: RestartFailureKind.refused,
      );
    }
    final reattach = changesDartDefines(dartDefines);
    if (reattach && isWeb) {
      return const RestartFailure(
        'Changing dart-defines in a running session is not supported on web '
        'yet. Run again with reset: true to start a session with them.',
        kind: RestartFailureKind.refused,
      );
    }
    final newDartDefines = {..._attachDartDefines, ...dartDefines};

    final String testFile;
    try {
      testFile = _testFinderFactory
          .create(bundleTarget.testDirectory)
          .findTest(target, bundleTarget.testFileSuffix);
    } on ToolExit catch (err) {
      return RestartFailure(err.message, kind: RestartFailureKind.refused);
    }

    final bundle = _testBundler.getBundledTestFile(bundleTarget.testDirectory);
    final previousBundle = bundle.existsSync()
        ? bundle.readAsStringSync()
        : null;
    _testBundler.createDevelopTestBundle(bundleTarget.testDirectory, testFile);

    final previousDartDefines = _attachDartDefines;
    // A replaced `flutter attach` compiles with the new defines whether or not
    // the restart through it succeeds.
    var attachHasNewDefines = reattach;
    if (reattach) {
      _attachDartDefines = newDartDefines;
    }
    void settle(RestartFailure? failure) {
      if (failure == null) {
        _currentTestFile = testFile;
        return;
      }
      if (!attachHasNewDefines) {
        _attachDartDefines = previousDartDefines;
      }
      if (previousBundle != null) {
        bundle.writeAsStringSync(previousBundle);
      }
    }

    final failure = await _restartWithOutcome(
      target,
      timeout: timeout,
      start: (onCompleted, onFailed) {
        if (reattach) {
          unawaited(() async {
            try {
              await _flutterTool.reattach(
                dartDefines: newDartDefines,
                onCompleted: onCompleted,
                onFailed: onFailed,
              );
            } on Object catch (err) {
              if (err is StateError) {
                attachHasNewDefines = false;
              }
              onFailed('Could not attach with the new defines: $err');
            }
          }());
        } else {
          _hotRestart(onCompleted: onCompleted, onFailed: onFailed);
        }
      },
    );
    if (failure?.settled case final settled?) {
      unawaited(settled.then(settle));
    } else {
      settle(failure);
    }
    return failure;
  }

  /// Hot-restarts the running session into the test it runs, as `r` does.
  ///
  /// Returns null once the app restarted. Otherwise returns why it did not,
  /// with the compiler output when the program does not compile. A restart
  /// that is still running refuses another one.
  Future<RestartFailure?> restartCurrent({
    Duration timeout = const Duration(minutes: 2),
  }) {
    if (_switchingTo case final other?) {
      return Future.value(
        RestartFailure(
          'The hot restart into $other is still running. Wait for it to end, '
          'then run again.',
          kind: RestartFailureKind.busy,
        ),
      );
    }
    return _restartWithOutcome(
      _currentTestFile ?? 'the running test',
      timeout: timeout,
      start: (onCompleted, onFailed) =>
          _hotRestart(onCompleted: onCompleted, onFailed: onFailed),
    );
  }

  void _hotRestart({
    required void Function() onCompleted,
    required void Function(String compilerOutput) onFailed,
  }) {
    if (_device?.targetPlatform == TargetPlatform.web) {
      unawaited(
        _webTestBackend.hotRestart(
          _entrypointPath,
          onCompleted: onCompleted,
          onFailed: onFailed,
        ),
      );
    } else {
      _flutterTool.hotRestart(onCompleted: onCompleted, onFailed: onFailed);
    }
  }

  /// Runs the hot restart [start] begins and waits for its outcome: null once
  /// it completed, otherwise why it did not. Log entries are held back until
  /// then, since they belong to the program being replaced.
  ///
  /// `flutter attach` goes on with a restart after [timeout], so a timed out
  /// restart keeps the gate closed and stays in flight until it ends.
  Future<RestartFailure?> _restartWithOutcome(
    String target, {
    required Duration timeout,
    required void Function(
      void Function() onCompleted,
      void Function(String compilerOutput) onFailed,
    )
    start,
  }) async {
    final isWeb = _device?.targetPlatform == TargetPlatform.web;
    final outcome = Completer<RestartFailure?>();
    void onCompleted() {
      if (!outcome.isCompleted) {
        outcome.complete(null);
      }
    }

    void onFailed(String compilerOutput) {
      if (!outcome.isCompleted) {
        outcome.complete(
          RestartFailure(
            compilerOutput.isEmpty
                ? '${isWeb ? 'flutter run' : 'flutter attach'} rejected the '
                      'hot restart.'
                : compilerOutput,
            kind: RestartFailureKind.rejected,
          ),
        );
      }
    }

    void end() {
      _acceptLogEntries = true;
      _switchingTo = null;
    }

    _acceptLogEntries = false;
    _switchingTo = target;
    var inFlight = false;
    try {
      start(onCompleted, onFailed);
      return await outcome.future.timeout(timeout);
    } on TimeoutException {
      inFlight = true;
      return RestartFailure(
        'The hot restart into $target did not finish within '
        '${timeout.inSeconds}s. It is still running and takes effect if it '
        'finishes.',
        kind: RestartFailureKind.timedOut,
        settled: outcome.future.whenComplete(end),
      );
    } finally {
      if (!inFlight) {
        end();
      }
    }
  }

  /// Runs the full develop flow: discover device, read config, bundle test,
  /// build, execute, and attach for hot restart.
  Future<void> run(DevelopOptions options) async {
    final config = _pubspecReader.read();
    final testDirectory = config.testDirectory;

    final testFinder = _testFinderFactory.create(testDirectory);
    final target = testFinder.findTest(options.target, config.testFileSuffix);
    _logger.detail('Received test target: $target');

    if (options.buildMode == BuildMode.release) {
      throwToolExit('Cannot use release build mode with develop');
    }

    _bundleTarget = null;
    _currentTestFile = target;
    if (options.generateBundle) {
      _testBundler.createDevelopTestBundle(testDirectory, target);
      _bundleTarget = (
        testDirectory: testDirectory,
        testFileSuffix: config.testFileSuffix,
      );
    }

    final androidFlavor = options.flavor ?? config.android.flavor;
    final iosFlavor = options.flavor ?? config.ios.flavor;
    if (androidFlavor != null) {
      _logger.detail('Received Android flavor: $androidFlavor');
    }
    if (iosFlavor != null) {
      _logger.detail('Received iOS flavor: $iosFlavor');
    }

    if (options.buildName != null) {
      _logger.detail('Received build name: ${options.buildName}');
    }
    if (options.buildNumber != null) {
      _logger.detail('Received build number: ${options.buildNumber}');
    }

    final devices = await _deviceFinder.find(
      options.devices,
      flutterCommand: options.flutterCommand,
    );
    final device = devices.single;
    _device = device;

    if (options.checkCompatibility) {
      await _compatibilityChecker.checkVersionsCompatibility(
        flutterCommand: options.flutterCommand,
        targetPlatform: device.targetPlatform,
      );
    }

    // `flutter logs` doesn't work on macOS, so we don't support it for now
    // https://github.com/leancodepl/patrol/issues/1974
    if (device.targetPlatform == TargetPlatform.macOS) {
      throwToolExit('macOS is not supported with develop');
    }

    // Reject before writing the develop entrypoint proxy, so a failed run does
    // not leave integration_test/patrol_test_bundle.dart behind.
    if (device.targetPlatform == TargetPlatform.windows) {
      throwToolExit('Windows is not supported with develop');
    }

    if (device.targetPlatform == TargetPlatform.web) {
      _assertWebHotRestartSupported(options.flutterCommand);
    }

    // For web, use the bundle file directly (like the test command does),
    // because the proxy entrypoint in integration_test/ causes broken
    // relative imports under the web compiler.
    final isWeb = device.targetPlatform == TargetPlatform.web;
    _flutterTool.testSwitcher = _bundleTarget == null
        ? null
        : TestSwitcher(
            listTests: () => [
              for (final testFile in testFinder.findAllTests(
                testFileSuffix: config.testFileSuffix,
              ))
                p.relative(testFile),
            ],
            currentTest: () => switch (_currentTestFile) {
              final testFile? => p.relative(testFile),
              null => null,
            },
            switchTo: restartInto,
          );
    final File entrypoint;
    if (isWeb) {
      entrypoint = _testBundler.getBundledTestFile(testDirectory);
    } else {
      _testBundler.ensureEntrypoint(testDirectory);
      entrypoint = _testBundler.getEntrypointFile(testDirectory);
    }
    _entrypointPath = entrypoint.path;
    final signalSubscriptions = _registerProxyCleanupOnSignals(testDirectory);
    Future<void> cleanupProxy() async {
      _testBundler.deleteEntrypointProxy(testDirectory);
    }

    _logger.detail('Received device: ${device.name} (${device.id})');

    final prebuiltApksDir = options.prebuiltApksDir;
    if (prebuiltApksDir != null &&
        device.targetPlatform != TargetPlatform.android) {
      throwToolExit('--use-prebuilt-apks is supported on Android only');
    }

    final packageName = options.packageName ?? config.android.packageName;
    final bundleId = options.bundleId ?? config.ios.bundleId;
    final androidAppName = options.appName ?? config.android.appName;
    final iosAppName = options.appName ?? config.ios.appName;
    final macosAppName = options.appName ?? config.macos.appName;

    String? iOSInstalledAppsEnvVariable;
    if (device.targetPlatform == TargetPlatform.iOS) {
      iOSInstalledAppsEnvVariable = await _iosTestBackend
          .getInstalledAppsEnvVariable(device.id);
    }

    if (config.screenshotOnFailure) {
      _logger.warn(
        "screenshot_on_failure is not supported in 'patrol develop'; native "
        "screenshots are only collected by 'patrol test'.",
      );
    }

    final customDartDefines = {
      ..._dartDefinesReader.fromFile(),
      ..._dartDefinesReader.fromCli(args: options.dartDefines),
    };
    final internalDartDefines = {
      'PATROL_APP_PACKAGE_NAME': packageName,
      'PATROL_APP_BUNDLE_ID': bundleId,
      'PATROL_MACOS_APP_BUNDLE_ID': config.macos.bundleId,
      'PATROL_ANDROID_APP_NAME': androidAppName,
      'PATROL_IOS_APP_NAME': iosAppName,
      'PATROL_MACOS_APP_NAME': macosAppName,
      'INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE': 'false',
      'PATROL_TEST_LABEL_ENABLED': options.displayLabel.toString(),
      'PATROL_TEST_DIRECTORY': config.testDirectory,
      // Collected only by `patrol test`; `develop` never pulls them, so don't
      // capture on the device here (warned about above).
      'PATROL_SCREENSHOT_ON_FAILURE': 'false',
      // develop-specific
      ...{
        'PATROL_HOT_RESTART': 'true',
        'PATROL_IOS_INSTALLED_APPS': iOSInstalledAppsEnvVariable,
      },
      'PATROL_TEST_SERVER_PORT': options.testServerPort.toString(),
      'PATROL_APP_SERVER_PORT': options.appServerPort.toString(),
    }.withNullsRemoved();

    final dartDefines = {...customDartDefines, ...internalDartDefines};
    _logger.detail(
      'Received ${dartDefines.length} --dart-define(s) '
      '(${customDartDefines.length} custom, '
      '${internalDartDefines.length} internal)',
    );
    for (final dartDefine in customDartDefines.entries) {
      _logger.detail('Received custom --dart-define: ${dartDefine.key}');
    }
    for (final dartDefine in internalDartDefines.entries) {
      _logger.detail(
        'Received internal --dart-define: '
        '${dartDefine.key}=${dartDefine.value}',
      );
    }

    final mergedDartDefines = mergeDartDefines(
      options.dartDefineFromFilePaths,
      dartDefines,
      _dartDefinesReader,
    );
    _attachDartDefines = mergedDartDefines;
    _internalDartDefineKeys = internalDartDefines.keys.toSet();

    final flavor = switch (device.targetPlatform) {
      TargetPlatform.android => androidFlavor,
      TargetPlatform.iOS => iosFlavor,
      TargetPlatform.macOS => iosFlavor,
      // Linux has no pubspec config, so the flavor comes only from --flavor.
      TargetPlatform.linux => options.flavor,
      _ => null,
    };

    final flutterOpts = FlutterAppOptions(
      command: options.flutterCommand,
      target: entrypoint.path,
      flavor: flavor,
      buildMode: options.buildMode,
      dartDefines: mergedDartDefines,
      dartDefineFromFilePaths: options.dartDefineFromFilePaths,
      buildName: options.buildName,
      buildNumber: options.buildNumber,
    );

    warnIfEmitTestManifestOnWeb(
      targetPlatform: device.targetPlatform,
      flag: options.emitTestManifest,
      logger: _logger,
    );
    // A hot-restart session runs through runtime discovery, so develop only
    // generates native tests when asked to. They then cover just its target.
    final emitTestManifest = resolveEmitTestManifest(
      targetPlatform: device.targetPlatform,
      flag: options.emitTestManifest,
      pubspecValue: config.emitTestManifest,
      testDirectory: config.projectTestDirectory,
      logger: _logger,
      defaultValue: false,
      setupProblem: device.targetPlatform == TargetPlatform.iOS
          ? _iosTestBackend.discoverySetupProblem()
          : null,
    );

    final androidOpts = AndroidAppOptions(
      flutter: flutterOpts,
      packageName: packageName,
      appServerPort: options.appServerPort,
      testServerPort: options.testServerPort,
      uninstall: options.uninstall,
      emitTestManifest: emitTestManifest,
      testLayout: device.targetPlatform == TargetPlatform.android
          ? _androidTestBackend.detectTestLayout()
          : AndroidTestLayout.inApp,
    );

    final iosOpts = IOSAppOptions(
      flutter: flutterOpts,
      bundleId: bundleId,
      scheme: options.buildMode.createScheme(iosFlavor),
      configuration: options.buildMode.createConfiguration(iosFlavor),
      simulator: !device.real,
      simulatorId: device.real ? null : device.id,
      osVersion: options.iosVersion ?? 'latest',
      appServerPort: options.appServerPort,
      testServerPort: options.testServerPort,
      emitTestManifest: emitTestManifest,
    );

    final macosOpts = MacOSAppOptions(
      flutter: flutterOpts,
      scheme: options.buildMode.createScheme(iosFlavor),
      configuration: options.buildMode.createConfiguration(iosFlavor),
      appServerPort: options.appServerPort,
      testServerPort: options.testServerPort,
    );

    final webOpts = WebAppOptions(flutter: flutterOpts);

    final linuxOpts = LinuxAppOptions(
      flutter: flutterOpts,
      appServerPort: options.appServerPort,
    );

    try {
      if (prebuiltApksDir == null) {
        await _build(androidOpts, iosOpts, macosOpts, webOpts, device);
      } else {
        _logger.info(
          'Skipping build, using prebuilt APKs from $prebuiltApksDir',
        );
        await _androidTestBackend.prepareSourcesForAttach(flutterOpts);
      }
      await _preExecute(androidOpts, iosOpts, device, options.uninstall);
      if (prebuiltApksDir != null) {
        // After _preExecute, so the optional uninstall can't race the install.
        // Installing here (not inside _execute) makes a bad directory or a
        // failed install a setup error that aborts the run, instead of an
        // async failure while the CLI is already waiting on flutter attach.
        await _androidTestBackend.installPrebuiltApks(
          apksDir: prebuiltApksDir,
          device: device,
        );
      }
      await _execute(
        flutterOpts,
        androidOpts,
        iosOpts,
        macosOpts,
        webOpts,
        linuxOpts,
        uninstall: options.uninstall,
        device: device,
        openDevtools: options.openDevtools,
        onQuitCleanup: cleanupProxy,
        showFlutterLogs: false,
        hideTestSteps: options.hideTestSteps,
        clearTestSteps: options.clearTestSteps,
        videoConfig: options.videoConfig,
        prebuiltApksDir: prebuiltApksDir,
      );
    } finally {
      for (final sub in signalSubscriptions) {
        await sub.cancel();
      }
      await cleanupProxy();
    }
  }

  Future<void> _build(
    AndroidAppOptions androidOpts,
    IOSAppOptions iosOpts,
    MacOSAppOptions macosOpts,
    WebAppOptions webOpts,
    Device device,
  ) async {
    final buildAction = switch (device.targetPlatform) {
      TargetPlatform.android => () => _androidTestBackend.build(androidOpts),
      TargetPlatform.iOS => () => _iosTestBackend.build(iosOpts),
      TargetPlatform.macOS => () => _macosTestBackend.build(macosOpts),
      TargetPlatform.web => () => _webTestBackend.buildForDevelop(webOpts),
      TargetPlatform.windows => () => throwToolExit(
        'Windows is not supported with develop',
      ),
      // `flutter run` builds the app in develop.
      TargetPlatform.linux => Future<void>.value,
    };

    try {
      await buildAction();
    } catch (err, st) {
      _logger
        ..err('$err')
        ..detail('$st')
        ..err(_defaultFailureMessage);
      rethrow;
    }
  }

  Future<void> _preExecute(
    AndroidAppOptions androidOpts,
    IOSAppOptions iosOpts,
    Device device,
    bool uninstall,
  ) async {
    if (!uninstall) {
      return;
    }
    _logger.detail('Will uninstall apps before running tests');

    Future<void> Function()? action;
    switch (device.targetPlatform) {
      case TargetPlatform.android:
        action = () => _androidTestBackend.uninstall(androidOpts, device);
      case TargetPlatform.iOS:
        final bundleId = iosOpts.bundleId;
        if (bundleId != null) {
          action = () => _iosTestBackend.uninstall(
            appId: bundleId,
            flavor: iosOpts.flutter.flavor,
            device: device,
          );
        }
      case TargetPlatform.macOS:
      case TargetPlatform.web:
      case TargetPlatform.windows:
      case TargetPlatform.linux:
    }

    try {
      await action?.call();
    } catch (_) {
      // ignore any failures, we don't care
    }
  }

  /// `flutter logs` resolves the iOS app package without a build
  /// configuration, so it needs a scheme named Runner and takes no option to
  /// pick another - on a flavored iOS project it exits right away. There
  /// `showFlutterLogs` falls back to Patrol's own log stream, and
  /// `forwardFlutterLogs` tells `flutter attach` not to open its own. When
  /// attach needs the Dart VM service URL, it comes from Patrol's stream too.
  @visibleForTesting
  static ({bool showFlutterLogs, bool forwardFlutterLogs}) resolveFlutterLogs({
    required TargetPlatform targetPlatform,
    required String? flavor,
    required bool showFlutterLogs,
  }) {
    final flutterLogsUnavailable =
        targetPlatform == TargetPlatform.iOS && flavor != null;

    return (
      showFlutterLogs: showFlutterLogs || flutterLogsUnavailable,
      forwardFlutterLogs: !flutterLogsUnavailable,
    );
  }

  Future<void> _execute(
    FlutterAppOptions flutterOpts,
    AndroidAppOptions android,
    IOSAppOptions iosOpts,
    MacOSAppOptions macos,
    WebAppOptions web,
    LinuxAppOptions linux, {
    required bool uninstall,
    required Device device,
    required bool openDevtools,
    required Future<void> Function() onQuitCleanup,
    required bool showFlutterLogs,
    required bool hideTestSteps,
    required bool clearTestSteps,
    VideoRecordingConfig? videoConfig,
    String? prebuiltApksDir,
  }) async {
    Future<void> Function() action;
    Future<void> Function()? finalizer;

    // Ends what is still running on the device when the user quits.
    Future<void> Function()? stopOnDevice;
    String? appId;

    final attachUsingUrl = shouldAttachUsingUrl(device);
    final flutterLogs = resolveFlutterLogs(
      targetPlatform: device.targetPlatform,
      flavor: flutterOpts.flavor,
      showFlutterLogs: showFlutterLogs,
    );

    // Patrol's own iOS log stream starts before the app does, so it sees the
    // Dart VM service URL that a later `flutter logs` can miss.
    final vmServiceUrlCompleter =
        attachUsingUrl && device.targetPlatform == TargetPlatform.iOS
        ? Completer<String>()
        : null;

    // Prebuilt APKs carry a placeholder test baked in at build time, which
    // runs as soon as the app launches. Its log entries would be mistaken for
    // results of *our* test (e.g. by patrol_mcp) and would start video
    // recordings of the wrong program, so the backend drops entries until
    // `flutter attach` reports the restart into the requested target as
    // COMPLETED. Logcat delivery is asynchronous, so opening the gate when the
    // restart is merely requested could still let a buffered entry of the
    // placeholder through. [restartInto] closes the same gate for the test it
    // replaces.
    _acceptLogEntries = prebuiltApksDir == null;
    final gatedOnLogEntry = onLogEntry == null ? null : _onBackendLogEntry;

    switch (device.targetPlatform) {
      case TargetPlatform.android:
        appId = android.packageName;
        action = prebuiltApksDir != null
            ? () => _androidTestBackend.executePrebuilt(
                android,
                device,
                showFlutterLogs: showFlutterLogs,
                hideTestSteps: hideTestSteps,
                clearTestSteps: clearTestSteps,
                onLogEntry: onLogEntry,
                videoConfig: videoConfig,
                acceptLogEntries: () => _acceptLogEntries,
              )
            : () => _androidTestBackend.execute(
                android,
                device,
                interruptible: true,
                showFlutterLogs: showFlutterLogs,
                hideTestSteps: hideTestSteps,
                flavor: flutterOpts.flavor,
                clearTestSteps: clearTestSteps,
                onLogEntry: gatedOnLogEntry,
                videoConfig: videoConfig,
              );
        final package = android.packageName;
        if (package != null) {
          // Quitting with `q` and disposing on SIGINT both stop the device
          // side; whichever comes second waits for the first.
          Future<void>? stopping;
          Future<void> stop() => stopping ??= _androidTestBackend
              .stopInstrumentation(package, device);
          stopOnDevice = stop;
          _androidTestBackend.stopOnDispose(stop);
          if (uninstall) {
            finalizer = () => _androidTestBackend.uninstall(android, device);
          }
        }
      case TargetPlatform.macOS:
        appId = macos.bundleId;
        action = () =>
            _macosTestBackend.execute(macos, device, interruptible: true);
      case TargetPlatform.iOS:
        appId = iosOpts.bundleId;
        action = () => _iosTestBackend.execute(
          iosOpts,
          device,
          interruptible: true,
          showFlutterLogs: flutterLogs.showFlutterLogs,
          hideTestSteps: hideTestSteps,
          clearTestSteps: clearTestSteps,
          onLogEntry: gatedOnLogEntry,
          onVmServiceUrl: vmServiceUrlCompleter == null
              ? null
              : (url) {
                  if (!vmServiceUrlCompleter.isCompleted) {
                    vmServiceUrlCompleter.complete(url);
                  }
                },
          videoConfig: videoConfig,
        );
        final bundleId = iosOpts.bundleId;
        if (bundleId != null && uninstall) {
          finalizer = () => _iosTestBackend.uninstall(
            appId: bundleId,
            flavor: iosOpts.flutter.flavor,
            device: device,
          );
        }
      case TargetPlatform.web:
        action = () => _webTestBackend.develop(
          _flutterTool,
          web,
          device,
          showFlutterLogs: showFlutterLogs,
          hideTestSteps: hideTestSteps,
          clearTestSteps: clearTestSteps,
          stdin: _stdin,
          onLogEntry: gatedOnLogEntry,
          openDevtools: openDevtools,
        );
      case TargetPlatform.windows:
        throwToolExit('Windows is not supported with develop');
      case TargetPlatform.linux:
        action = () => _linuxTestBackend.develop(
          _flutterTool,
          linux,
          device,
          showFlutterLogs: showFlutterLogs,
          hideTestSteps: hideTestSteps,
          clearTestSteps: clearTestSteps,
          onLogEntry: onLogEntry,
          stdin: _stdin,
        );
    }

    // Set once the user quits. Stopping the instrumentation ends the build,
    // so after a quit the build ending is how the session ends, not a
    // failure, and the session lasts until the quit cleanup is done.
    Completer<void>? quit;

    try {
      if (device.targetPlatform == TargetPlatform.android) {
        await _androidTestBackend.startAdbServer();
      }
      final future = action();

      // If the backend settles before attach returns, the app shut down early.
      // Report it now instead of after attach (which blocks for the whole
      // session), so callers waiting on [onTestsCompleted] don't hang.
      var testsReported = false;
      void reportTestsCompleted(TestCompletionResult result) {
        if (testsReported) {
          return;
        }
        testsReported = true;
        onTestsCompleted?.call(result);
      }

      // Once the app is gone that URL will never come, so fail the
      // wait instead of hanging the session.
      void failPendingVmServiceUrl() {
        if (vmServiceUrlCompleter != null &&
            !vmServiceUrlCompleter.isCompleted) {
          vmServiceUrlCompleter.completeError(
            const ToolExit(
              'The app exited before it printed the Dart VM service URL, so '
              'hot restart could not attach',
            ),
          );
        }
      }

      unawaited(
        future.then(
          (_) {
            if (quit == null) {
              reportTestsCompleted(const TestCompletionResult(success: true));
            }
            failPendingVmServiceUrl();
          },
          onError: (Object err, StackTrace st) {
            if (quit == null && err is! ToolInterrupted) {
              reportTestsCompleted(
                TestCompletionResult(success: false, error: err),
              );
            }
            failPendingVmServiceUrl();
          },
        ),
      );

      // Web and Linux run the app with `flutter run`, which hot restarts it.
      if (device.targetPlatform
          case != TargetPlatform.web && != TargetPlatform.linux) {
        final attached = _flutterTool.attachForHotRestart(
          flutterCommand: flutterOpts.command,
          deviceId: device.id,
          target: flutterOpts.target,
          appId: appId,
          dartDefines: flutterOpts.dartDefines,
          openDevtools: openDevtools,
          attachUsingUrl: attachUsingUrl,
          debugUrl: vmServiceUrlCompleter?.future,
          forwardFlutterLogs: flutterLogs.forwardFlutterLogs,
          removeAdbForwards: device.targetPlatform == TargetPlatform.android,
          // Stop the device side first, so the Gradle run waiting on
          // `am instrument` ends on its own while the backend is disposed. The
          // uninstall runs here because the quit handler exits the process right
          // after this returns; it is bounded because a device that is gone
          // never answers.
          onQuit: () async {
            final done = quit = Completer<void>();
            try {
              await stopOnDevice?.call();
              await _boundedUninstall(finalizer);
            } finally {
              try {
                await onQuitCleanup();
              } finally {
                done.complete();
              }
            }
          },
        );
        if (prebuiltApksDir == null) {
          await attached;
        } else {
          // No Gradle ran before this point, so nothing has verified that the
          // instrumentation came up. `attached` completes once attach connects
          // or exits without attaching; fail if the backend settles first or
          // attach is dead, instead of waiting for a session that can't start.
          final backendExitedFirst = await Future.any<bool>([
            attached.then((_) => false),
            future.then((_) => true, onError: (Object _) => true),
          ]);
          if (backendExitedFirst) {
            throwToolExit(
              'The instrumentation exited before `flutter attach` could '
              'connect - the app never came up. See the logs above.',
            );
          }
          if (_flutterTool.attachExitCode case final code?) {
            throwToolExit(
              '`flutter attach` exited with code $code, so the session ends: '
              'with --use-prebuilt-apks the requested target starts only '
              'through a hot restart, which needs `flutter attach`.',
            );
          }
          _logger.info(
            'Prebuilt APKs: the app launched with the placeholder test baked '
            'in at build time; hot restarting with the requested target...',
          );
          _flutterTool.hotRestart(
            onCompleted: () => _acceptLogEntries = true,
            // The placeholder is gone once a restart was attempted, so open
            // the gate anyway; otherwise a compile error in the target would
            // keep every later entry (after the user's fix + `r`) hidden.
            onFailed: (_) {
              _acceptLogEntries = true;
              _logger.warn(
                'Hot restart into the requested target failed. Fix the '
                'error above and press r.',
              );
            },
          );
        }
      }

      try {
        await future;
      } on ToolInterrupted {
        rethrow;
      } catch (err) {
        if (quit == null) {
          reportTestsCompleted(
            TestCompletionResult(success: false, error: err),
          );
          rethrow;
        }
      }
      if (quit case final quit?) {
        await quit.future;
        return;
      }
      reportTestsCompleted(const TestCompletionResult(success: true));
    } on ToolExit {
      rethrow;
    } on ToolInterrupted {
      rethrow;
    } catch (err, st) {
      _logger
        ..err('$err')
        ..detail('$st')
        ..err(_defaultFailureMessage);
      rethrow;
    } finally {
      try {
        if (quit == null) {
          await _boundedUninstall(finalizer);
        }
      } catch (err) {
        _logger.err('Failed to call finalizer: $err');
        rethrow;
      }
    }
  }

  /// Runs [finalizer], the uninstall, for at most [_uninstallTimeout]: a device
  /// that is gone never answers it.
  Future<void> _boundedUninstall(Future<void> Function()? finalizer) async {
    await finalizer?.call().timeout(
      _uninstallTimeout,
      onTimeout: () => _logger.warn(
        'Uninstalling the app did not finish within '
        '${_uninstallTimeout.inSeconds}s, moving on.',
      ),
    );
  }

  static const _uninstallTimeout = Duration(seconds: 30);

  static const _defaultFailureMessage =
      'See the logs above to learn what happened. Also consider running with '
      "--verbose. If the logs still aren't useful, then it's a bug - please "
      'report it.';

  List<StreamSubscription<ProcessSignal>> _registerProxyCleanupOnSignals(
    String testDirectory,
  ) {
    return watchStopSignals((signal) {
      _logger.detail('Received $signal, removing devtools proxy entrypoint');
      _testBundler.deleteEntrypointProxy(testDirectory);
    });
  }
}
