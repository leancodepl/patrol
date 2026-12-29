import 'dart:async';
import 'dart:convert';
import 'dart:io' show Process;

import 'package:dispose_scope/dispose_scope.dart';
import 'package:file/file.dart';
import 'package:glob/glob.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' show join;
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/base/process.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/crossplatform/flutter_tool.dart'
    show getObservationUrl;
import 'package:patrol_cli/src/crossplatform/patrol_build_environment.dart';
import 'package:patrol_cli/src/crossplatform/test_manifest.dart';
import 'package:patrol_cli/src/crossplatform/test_manifest_generator.dart';
import 'package:patrol_cli/src/crossplatform/video_recording_config.dart';
import 'package:patrol_cli/src/crossplatform/video_recording_manager.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_host_server.dart';
import 'package:patrol_cli/src/ios/ios_video_recording_manager.dart';
import 'package:patrol_cli/src/ios/simulator_hinge.dart';
import 'package:patrol_cli/src/ios/xcode_test_codegen.dart';
import 'package:patrol_cli/src/report/report_config.dart';
import 'package:patrol_cli/src/report/run_reporter.dart';
import 'package:patrol_log/patrol_log.dart';
import 'package:patrol_log/patrol_log_reader.dart';
import 'package:platform/platform.dart';
import 'package:process/process.dart';

enum BuildMode {
  debug,
  profile,
  release;

  static const _defaultScheme = 'Runner';

  /// Name of this build mode in the Xcode Build Configuration format.
  ///
  /// Flutter build mode name starts with with a lowercase letter, for example
  /// `debug` or `release`.
  ///
  /// Xcode Build Configuration names starts with an uppercase letter, for
  /// example 'Debug' or 'Release'.
  String get xcodeName => name.replaceFirst(name[0], name[0].toUpperCase());

  // It's the same as xcodeName, but let's keep it for clarity.
  /// Name of this build mode as a part of Gradle task name.
  String get androidName => xcodeName;

  String createScheme(String? flavor) {
    if (flavor == null) {
      return _defaultScheme;
    }
    return flavor;
  }

  String createConfiguration(String? flavor) {
    if (flavor == null) {
      return xcodeName;
    }
    return '$xcodeName-$flavor';
  }
}

/// Where iOS `--record-video` gets the videos from.
enum IOSVideoSource {
  /// XCTest's own recordings in the `.xcresult` (Xcode 16+, iOS 17+).
  xcresult,

  /// `xcrun simctl io recordVideo` per test (simulators only).
  simctl,
}

class IOSTestBackend {
  IOSTestBackend({
    required ProcessManager processManager,
    required Platform platform,
    required FileSystem fs,
    required Directory rootDirectory,
    required DisposeScope parentDisposeScope,
    required Logger logger,
  }) : _processManager = processManager,
       _platform = platform,
       _fs = fs,
       _rootDirectory = rootDirectory,
       _disposeScope = DisposeScope(),
       _logger = logger {
    _disposeScope.disposedBy(parentDisposeScope);
  }

  static const _xcodebuildInterrupted = -15;

  final ProcessManager _processManager;
  final Platform _platform;
  final FileSystem _fs;
  final Directory _rootDirectory;
  final DisposeScope _disposeScope;
  final Logger _logger;

  Future<void> build(IOSAppOptions options) async {
    await _disposeScope.run((scope) async {
      final subject = options.description;
      final task = _logger.task(
        'Building $subject (${options.flutter.buildMode.name})',
      );

      Process process;

      final isRealDevice = !options.simulator;
      final isReleaseMode = options.flutter.buildMode == BuildMode.release;
      if (isRealDevice && !isReleaseMode) {
        throwToolExit(
          'Running on physical iOS devices is possible only in release mode',
        );
      }

      // Build-time test discovery (experimental, opt-in). Runs a host
      // `flutter test` in discovery mode that writes a manifest of the Dart
      // test tree. Failures are non-fatal: the native side falls back to
      // runtime discovery when the manifest is absent.
      // Always start from a clean slate: drop any previously generated .inc so a
      // stale one can't be #included and silently run old tests. On discovery
      // failure the file stays absent, so the static #include fails loudly
      // instead of compiling stale tests.
      final generatedInc = _generatedIncFile;
      if (generatedInc.existsSync()) {
        generatedInc.deleteSync();
      }

      if (options.emitTestManifest) {
        _verifyStaticRunnerSetup();
        final manifestPath = await TestManifestGenerator(
          processManager: _processManager,
          rootDirectory: _rootDirectory,
          logger: _logger,
        ).generate(options.flutter, scope, targetPlatform: TargetPlatform.iOS);
        if (manifestPath == null) {
          throwToolExit(
            'Build-time test discovery failed; fix the errors above or disable '
            'emit_test_manifest.',
          );
        }
        _generateXcodeTests(manifestPath);
      } else {
        _verifyRuntimeRunnerSetup();
      }

      // flutter build ios --config-only

      var flutterBuildKilled = false;
      process = await _processManager.start(
        options.toFlutterBuildInvocation(options.flutter.buildMode),
        runInShell: true,
      );
      scope.addDispose(() {
        process.kill();
        flutterBuildKilled = true; // `flutter build` has exit code 0 on SIGINT
      });
      process.listenStdOut((l) => _logger.info('\t$l')).disposedBy(scope);
      process.listenStdErr((l) => _logger.err('\t$l')).disposedBy(scope);
      var exitCode = await process.exitCode;
      final flutterCommand = options.flutter.command;
      if (exitCode != 0) {
        final cause = '`$flutterCommand build ios` exited with code $exitCode';
        task.fail('Failed to build $subject ($cause)');
        throwToolExit(cause);
      } else if (flutterBuildKilled) {
        final cause = '`$flutterCommand build ios` was interrupted';
        task.fail('Failed to build $subject ($cause)');
        throwToolInterrupted(cause);
      }

      // xcodebuild build-for-testing

      process =
          await _processManager.start(
              options.buildForTestingInvocation(),
              environment: darwinEnvironment,
              runInShell: true,
              workingDirectory: _rootDirectory.childDirectory('ios').path,
            )
            ..disposedBy(scope);
      process.listenStdOut((l) => _logger.detail('\t$l')).disposedBy(scope);
      process.listenStdErr((l) => _logger.err('\t$l')).disposedBy(scope);
      exitCode = await process.exitCode;
      if (exitCode == 0) {
        task.complete('Completed building $subject');
      } else if (exitCode == _xcodebuildInterrupted) {
        const cause = 'xcodebuild was interrupted';
        task.fail('Failed to execute tests of $subject ($cause)');
        throwToolInterrupted(cause);
      } else {
        final cause = 'xcodebuild exited with code $exitCode';
        task.fail('Failed to build $subject ($cause)');
        throwToolExit(cause);
      }

      // Xcode 26.4+ includes _Testing_Foundation.framework which is loaded by
      // libXCTestSwiftSupport.dylib at app launch via @rpath. The xctestrun
      // generated by xcodebuild sets TestingEnvironmentVariables correctly but
      // omits __PLATFORMS__/.../Frameworks from UITargetAppEnvironmentVariables,
      // causing the Runner app to crash with "Library missing" at launch.
      // Patch the xctestrun to add the missing framework search path.
      if (options.simulator) {
        final sdkVersion = await getSdkVersion(real: false);
        final xctestRunFile = await xcTestRunPath(
          real: false,
          scheme: options.scheme,
          sdkVersion: sdkVersion,
        );
        await _patchXcTestRunFrameworkPath(xctestRunFile);
      }
    });
  }

  /// Fails fast when build-time discovery is enabled but the iOS UITest runner
  /// hasn't been switched to the static form. The generated
  /// `PatrolGeneratedTests.inc` is only compiled in when `RunnerUITests.m` uses
  /// the STATIC macro and `#include`s that file; otherwise the build would
  /// silently fall back to runtime discovery, which is confusing.
  void _verifyStaticRunnerSetup() {
    final runner = _runnerFile;
    // Missing target is surfaced by the regular xcodebuild step; nothing to
    // guard here.
    if (!runner.existsSync()) {
      return;
    }

    if (_usesLegacyStaticRunner(runner)) {
      throwToolExit(
        '${runner.path} #includes PatrolGeneratedTests.inc between the '
        'PATROL_INTEGRATION_TEST_IOS_RUNNER_STATIC_BEGIN and _END macros. The '
        'generated file now declares whole test classes and cannot be compiled '
        'inside another class. Replace the macros with:\n'
        '\n'
        '  PATROL_INTEGRATION_TEST_IOS_RUNNER_STATIC_BASE(RunnerUITests)\n'
        '  #include "PatrolGeneratedTests.inc"\n'
        '\n'
        'See https://patrol.leancode.co/documentation/ci/build-time-test-discovery',
      );
    }

    if (_usesStaticRunner(runner)) {
      return;
    }

    throwToolExit(
      "Build-time test discovery is enabled, but ${runner.path} isn't set up "
      'for it. Replace the PATROL_INTEGRATION_TEST_IOS_RUNNER(RunnerUITests) '
      'macro with the static form:\n'
      '\n'
      '  PATROL_INTEGRATION_TEST_IOS_RUNNER_STATIC_BASE(RunnerUITests)\n'
      '  #include "PatrolGeneratedTests.inc"\n'
      '\n'
      'See https://patrol.leancode.co/documentation/ci/build-time-test-discovery',
    );
  }

  /// Fails fast when the runner is static but discovery is off: nobody
  /// generates `PatrolGeneratedTests.inc` then, so the build would die on a bare
  /// `'PatrolGeneratedTests.inc' file not found`.
  void _verifyRuntimeRunnerSetup() {
    final runner = _runnerFile;
    if (!runner.existsSync() || !_usesStaticRunner(runner)) {
      return;
    }

    throwToolExit(
      '${runner.path} uses the static (build-time discovery) runner, but '
      'build-time discovery is disabled, so PatrolGeneratedTests.inc is never '
      'generated and the build cannot compile.\n'
      '\n'
      'Either enable discovery (patrol.emit_test_manifest: true in '
      'pubspec.yaml, or --emit-test-manifest), or go back to runtime discovery '
      'by restoring the PATROL_INTEGRATION_TEST_IOS_RUNNER(RunnerUITests) '
      'macro.\n'
      '\n'
      'See https://patrol.leancode.co/documentation/ci/build-time-test-discovery',
    );
  }

  bool get _isStaticRunner =>
      _runnerFile.existsSync() && _usesStaticRunner(_runnerFile);

  File get _runnerFile => _rootDirectory
      .childDirectory('ios')
      .childDirectory('RunnerUITests')
      .childFile('RunnerUITests.m');

  /// Whether [runner] is set up for build-time discovery: a static macro plus
  /// the `#include` that pulls in the generated tests.
  bool _usesStaticRunner(File runner) {
    final contents = runner.readAsStringSync();
    return contents.contains('PATROL_INTEGRATION_TEST_IOS_RUNNER_STATIC') &&
        contents.contains('#include "PatrolGeneratedTests.inc"');
  }

  /// Whether [runner] still has the 4.7.0 static form, with the `#include`
  /// between the STATIC_BEGIN/STATIC_END macros instead of after STATIC_BASE.
  bool _usesLegacyStaticRunner(File runner) {
    final contents = runner.readAsStringSync();
    final includeIndex = contents.indexOf(
      '#include "PatrolGeneratedTests.inc"',
    );
    final endIndex = contents.indexOf(
      'PATROL_INTEGRATION_TEST_IOS_RUNNER_STATIC_END',
    );
    return includeIndex != -1 && endIndex != -1 && includeIndex < endIndex;
  }

  /// Maps requested [onlyTests] entries to the generated XCTest selectors below
  /// the target, using the build-time manifest: a Dart test name becomes
  /// `<class>/<method>`, a test file path becomes the bare `<class>` so the whole
  /// file costs one selector. Empty in → empty out (run every generated class).
  /// Used by `patrol test-without-building --only`. Throws when the manifest is
  /// missing or nothing matches.
  List<String> _resolveOnlyTesting(List<String> onlyTests) {
    if (onlyTests.isEmpty) {
      return const [];
    }
    final manifest = TestManifest.loadFromBuild(_rootDirectory);
    if (manifest == null) {
      throwToolExit(
        'No build-time test manifest found. Run `patrol build ios '
        '--emit-test-manifest` (or set patrol.emit_test_manifest in pubspec) '
        'before `patrol test-without-building`.',
      );
    }
    final tests = manifest.tests;
    final selection = resolveOnlySelection(tests, onlyTests);
    if (selection.isEmpty) {
      throwToolExit(
        'None of the requested --only test(s) were found in the manifest.\n'
        'Pass an exact Dart test name or a test file path.\n'
        'Available tests:\n${tests.map((t) => '  ${t.dartName}').join('\n')}',
      );
    }
    if (selection.unmatched.isNotEmpty) {
      _logger.warn(
        'Ignoring --only ${selection.unmatched.join(', ')}: no such Dart test '
        'or test file in the manifest.',
      );
    }
    return [
      ...selection.classNames,
      ...selection.tests.map((name) => name.selector),
    ];
  }

  /// Every generated class, as an `-only-testing` selector, so a run restricted
  /// to Patrol's own tests stays restricted: the generated tests live in per-file
  /// subclasses now, and selecting the base class would select nothing. Empty for
  /// the runtime runner (whose tests are all in one class) and when the manifest
  /// is missing, in which case the whole target runs.
  List<String> _generatedClassSelectors() {
    if (!_isStaticRunner) {
      return const [];
    }
    final manifest = TestManifest.loadFromBuild(_rootDirectory);
    if (manifest == null) {
      return const [];
    }
    return generatePerFileTestNames(
      manifest.tests,
    ).map((name) => name.className).toSet().toList();
  }

  /// The generated static-XCTest include file, `#include`d by RunnerUITests.m.
  File get _generatedIncFile => _rootDirectory
      .childDirectory('ios')
      .childDirectory('RunnerUITests')
      .childFile('PatrolGeneratedTests.inc');

  /// Generates static XCTest methods from the manifest into the RunnerUITests
  /// target. The file is `#included` by RunnerUITests.m (between the
  /// PATROL_INTEGRATION_TEST_IOS_RUNNER_STATIC_BEGIN/END macros), so it compiles
  /// as part of the test target - no project.pbxproj surgery needed.
  ///
  /// Because the tests are now real, statically-discoverable XCTest methods,
  /// each can be selected individually with
  /// `-only-testing RunnerUITests/RunnerUITests/test_...`, which is what makes
  /// sharding across runners possible.
  void _generateXcodeTests(String manifestPath) {
    final output = _generatedIncFile;
    final count = XcodeTestCodegen(
      _fs,
    ).generate(manifestPath: manifestPath, outputPath: output.path);
    _logger.info('Generated $count static XCTest method(s) → ${output.path}');
  }

  /// Major iOS version in a `flutter devices` [sdk] string, or `null` when
  /// there is none (same pattern as flutter_tools).
  @visibleForTesting
  static int? iosMajorVersion(String? sdk) {
    final match = RegExp(r'iOS[ -](\d+)').firstMatch(sdk ?? '');
    return match == null ? null : int.parse(match.group(1)!);
  }

  /// Where `--record-video` gets the videos for [device] from, or `null` (with
  /// a warning) when it can't record them.
  ///
  /// `patrol test` takes XCTest's own per-test recordings out of the
  /// .xcresult, on simulators and physical devices alike. `patrol develop`
  /// kills the session before XCTest finalizes them, Xcode < 16 can't export
  /// them and XCTest records the screen on iOS 17+ only, so those record with
  /// simctl instead, which works on simulators only.
  @visibleForTesting
  Future<IOSVideoSource?> iosVideoSource(
    Device device, {
    required bool interruptible,
  }) async {
    if (interruptible) {
      return IOSVideoSource.simctl;
    }
    // Unknown version: assume a current iOS.
    final recordsScreen = (iosMajorVersion(device.sdk) ?? 17) >= 17;
    if (recordsScreen && await _canExportAttachments()) {
      return IOSVideoSource.xcresult;
    }
    if (!device.real) {
      return IOSVideoSource.simctl;
    }
    _logger.warn(
      recordsScreen
          ? 'Video recording on physical iOS devices requires Xcode 16 or '
                'newer.'
          : 'Video recording on physical iOS devices requires iOS 17 or newer.',
    );
    return null;
  }

  /// Extracts the Dart VM service URL from a device log line. Returns null
  /// unless [line] is the engine's "The Dart VM service is listening on"
  /// message.
  @visibleForTesting
  static String? extractVmServiceUrl(String line) {
    if (!line.contains('Dart VM service') || !line.contains('http')) {
      return null;
    }

    return getObservationUrl(line);
  }

  /// Executes the tests of the given [options] on the given [device].
  ///
  /// [build] must be called before this method.
  ///
  /// If [interruptible] is true, then no exception is thrown on SIGINT. This is
  /// used for Hot Restart.
  Future<void> execute(
    IOSAppOptions options,
    Device device, {
    bool interruptible = false,
    required bool showFlutterLogs,
    required bool hideTestSteps,
    required bool clearTestSteps,
    List<String> onlyTests = const [],
    void Function(Entry entry)? onLogEntry,
    void Function(String url)? onVmServiceUrl,
    VideoRecordingConfig? videoConfig,
    String? screenshotsOutputDir,
    ReportConfig? reportConfig,
  }) async {
    final onlyTesting = onlyTests.isNotEmpty
        ? _resolveOnlyTesting(onlyTests)
        : _generatedClassSelectors();
    await _disposeScope.run((scope) async {
      final reporter = RunReporter.maybe(
        rootDirectory: _rootDirectory,
        logger: _logger,
        config: reportConfig,
      );

      final recordVideo = videoConfig?.enabled ?? false;
      final videoSource = recordVideo
          ? await iosVideoSource(device, interruptible: interruptible)
          : null;
      final videosFromXcresult = videoSource == IOSVideoSource.xcresult;
      IOSVideoRecordingManager? videoRecordingManager;
      if (videoSource == IOSVideoSource.simctl) {
        videoRecordingManager = IOSVideoRecordingManager(
          processManager: _processManager,
          rootDirectory: _rootDirectory,
          logger: _logger,
          config: videoConfig!,
          device: device,
          scope: scope,
        )..onVideoSaved = reporter?.registerVideo;
      }
      if (recordVideo &&
          (videoConfig!.size != null || videoConfig.bitRate != null)) {
        _logger.warn(
          '--video-size and --video-bit-rate apply to Android only and are '
          'ignored on iOS.',
        );
      }

      final hostServer = device.real
          ? null
          : await _startHostServer(device, scope);

      final patrolLogCommand = device.real
          ? ['idevicesyslog', '-u', device.id]
          : [
              'xcrun',
              'simctl',
              'spawn',
              device.id,
              'log',
              'stream',
              '--type',
              'log',
              '--color',
              'none',
            ];

      // Read patrol logs from log stream
      final processLogs =
          await _processManager.start(patrolLogCommand, runInShell: true)
            ..disposedBy(scope);

      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final reportPath = resultBundlePath(timestamp: timestamp);

      StreamSubscription<void> listenPatrolLogs(
        void Function(String) onData, {
        Function? onError,
        void Function()? onDone,
        bool? cancelOnError,
      }) => processLogs.listenStdOut(
        (line) {
          final vmServiceUrl = extractVmServiceUrl(line);
          if (vmServiceUrl != null) {
            onVmServiceUrl?.call(vmServiceUrl);
          }

          onData(line);
        },
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

      final observer = reporter?.wrapOnLogEntry(onLogEntry) ?? onLogEntry;
      final patrolLogReader =
          PatrolLogReader(
              listenStdOut: listenPatrolLogs,
              scope: scope,
              log: _logger.info,
              reportPath: reportPath,
              showFlutterLogs: showFlutterLogs,
              hideTestSteps: hideTestSteps,
              clearTestSteps: clearTestSteps,
              onLogEntry:
                  videoRecordingManager?.wrapOnLogEntry(observer) ?? observer,
            )
            ..listen()
            ..startTimer();

      final subject = '${options.description} on ${device.description}';
      final task = _logger.task('Running $subject');

      final sdkVersion = await getSdkVersion(real: device.real);
      final xctestRunFile = await xcTestRunPath(
        real: device.real,
        scheme: options.scheme,
        sdkVersion: sdkVersion,
      );
      final recordingXcTestRun = videosFromXcresult
          ? await writeRecordingXcTestRun(xctestRunFile, timestamp: timestamp)
          : null;

      final int exitCode;
      try {
        final process =
            await _processManager.start(
                options.testWithoutBuildingInvocation(
                  device,
                  xcTestRunPath: recordingXcTestRun ?? xctestRunFile,
                  resultBundlePath: reportPath,
                  onlyTesting: onlyTesting,
                  staticRunner: _isStaticRunner,
                ),
                runInShell: true,
                environment: {
                  ..._platform.environment,
                  'TEST_RUNNER_PATROL_TEST_PORT': options.testServerPort
                      .toString(),
                  'TEST_RUNNER_PATROL_APP_PORT': options.appServerPort
                      .toString(),
                  if (hostServer != null)
                    'TEST_RUNNER_PATROL_HOST_PORT': hostServer.port.toString(),
                  if (interruptible) 'TEST_RUNNER_PATROL_DEVELOP': '1',
                },
                workingDirectory: _rootDirectory.childDirectory('ios').path,
              )
              ..disposedBy(_disposeScope);
        process.listenStdOut((l) => _logger.detail('\t$l')).disposedBy(scope);
        process.listenStdErr((l) => _logger.detail('\t$l')).disposedBy(scope);

        exitCode = await process.exitCode;
      } finally {
        if (recordingXcTestRun != null) {
          _deleteQuietly(recordingXcTestRun);
        }
      }
      patrolLogReader.stopTimer();
      processLogs.kill();

      // Cleanup video recording manager
      await videoRecordingManager?.dispose();

      // Extract native screenshots (failure and on-demand) and per-test screen
      // recordings from the .xcresult. Runs whether tests passed or failed -
      // before the exit-code check below that throws on failure - so failing
      // runs still yield their artifacts. Screenshots aren't gated on
      // `screenshot_on_failure`: on-demand captures need extracting too.
      // Skipped in develop, which reuses the bundle across hot restarts.
      var savedVideos = const <String>[];
      if (!interruptible &&
          (screenshotsOutputDir != null || videosFromXcresult)) {
        savedVideos = await extractAttachments(
          xcresultPath: reportPath,
          screenshotsOutputDir: screenshotsOutputDir,
          videoConfig: videosFromXcresult ? videoConfig : null,
          deviceId: device.id,
          onVideoSaved: reporter?.registerVideo,
        );
      }

      // Don't print the summary in develop
      if (!interruptible) {
        _logger.info(patrolLogReader.summary);
        final recordingSummary =
            videoRecordingManager?.recordingSummary ??
            videoRecordingSummary(savedVideos);
        if (recordingSummary != null) {
          _logger.info(recordingSummary);
        }
        reporter?.writeAndLog(
          platform: 'iOS',
          device: device,
          buildMode: options.flutter.buildMode.name,
          appDescription: options.description,
          nativeReportPath: reportPath,
          flavor: options.flutter.flavor,
          failure: exitCode == 0
              ? null
              : 'xcodebuild exited with code $exitCode',
        );
      }

      if (exitCode == 0) {
        task.complete('Completed executing $subject');
      } else if (exitCode != 0 && interruptible) {
        task.complete('App shut down on request');
      } else if (exitCode == _xcodebuildInterrupted) {
        const cause = 'xcodebuild was interrupted';
        task.fail('Failed to execute tests of $subject ($cause)');
        throwToolInterrupted(cause);
      } else {
        final cause = 'xcodebuild exited with code $exitCode';
        task.fail('Failed to execute tests of $subject ($cause)');
        throwToolExit(cause);
      }
    });
  }

  Future<IOSHostServer> _startHostServer(
    Device device,
    DisposeScope scope,
  ) async {
    final hostServer = await IOSHostServer.start(
      hinge: SimulatorHinge(
        deviceId: device.id,
        processManager: _processManager,
        fs: _fs,
        logger: _logger,
      ),
      logger: _logger,
    );
    scope.addDispose(hostServer.close);

    return hostServer;
  }

  /// Uninstalls the app under test and the test runner from [device].
  ///
  /// [flavor] is required to infer the test runner bundle ID.
  Future<void> uninstall({
    required String appId,
    required String? flavor,
    required Device device,
  }) async {
    if (device.real) {
      // uninstall from iOS device
      await _processManager.run([
        'ideviceinstaller',
        ...['--udid', device.id],
        ...['--uninstall', appId],
      ], runInShell: true);
    } else {
      // uninstall from iOS simulator
      await _processManager.run([
        'xcrun',
        'simctl',
        'uninstall',
        device.id,
        appId,
      ], runInShell: true);
    }

    // See rationale: https://github.com/leancodepl/patrol/issues/1094
    final appIdWithoutFlavor = stripFlavorFromAppId(appId, flavor);
    final testApp = '$appIdWithoutFlavor.RunnerUITests.xctrunner';

    if (device.real) {
      // uninstall from iOS device
      await _processManager.run([
        'ideviceinstaller',
        ...['--udid', device.id],
        ...['--uninstall', testApp],
      ], runInShell: true);
    } else {
      // uninstall from iOS simulator
      await _processManager.run([
        'xcrun',
        'simctl',
        'uninstall',
        device.id,
        testApp,
      ], runInShell: true);
    }
  }

  /// Removes [flavor] from the end of [appId].
  ///
  /// Assumes that [appId] and [flavor] are separated by a dot.
  @visibleForTesting
  String stripFlavorFromAppId(String appId, String? flavor) {
    if (flavor == null) {
      return appId;
    }

    final idx = appId.indexOf('.$flavor');

    if (idx == -1) {
      return appId;
    }

    return appId.substring(0, idx);
  }

  /// Patches the xctestrun file to include the platform Developer frameworks
  /// directory in UITargetAppEnvironmentVariables.DYLD_FRAMEWORK_PATH.
  ///
  /// Starting with Xcode 26.4, libXCTestSwiftSupport.dylib (bundled inside
  /// Runner.app) dynamically links _Testing_Foundation.framework via @rpath.
  /// The framework lives under __PLATFORMS__/.../Developer/Library/Frameworks
  /// but xcodebuild only adds that path to TestingEnvironmentVariables (the
  /// test runner), not to UITargetAppEnvironmentVariables (the app under test).
  /// This causes Runner to crash at launch with DYLD "Library missing".
  Future<void> _patchXcTestRunFrameworkPath(String xctestRunPath) async {
    const platformsFrameworks =
        '__PLATFORMS__/iPhoneSimulator.platform/Developer/Library/Frameworks';
    const plistKey =
        'RunnerUITests:UITargetAppEnvironmentVariables:DYLD_FRAMEWORK_PATH';

    // Read the current value.
    final readResult = await _processManager.run([
      '/usr/libexec/PlistBuddy',
      '-c',
      'Print :$plistKey',
      xctestRunPath,
    ], runInShell: true);

    final currentPath = readResult.stdOut.trim();
    if (currentPath.contains('__PLATFORMS__')) {
      _logger.detail('xctestrun already patched with platform frameworks path');
      return;
    }

    // Append the platform frameworks path.
    // Use Add when the key doesn't exist yet, Set when it does.
    final newPath = currentPath.isEmpty
        ? platformsFrameworks
        : '$currentPath:$platformsFrameworks';
    final plistCommand = readResult.exitCode != 0
        ? 'Add :$plistKey string $newPath'
        : 'Set :$plistKey $newPath';
    final setResult = await _processManager.run([
      '/usr/libexec/PlistBuddy',
      '-c',
      plistCommand,
      xctestRunPath,
    ], runInShell: true);

    if (setResult.exitCode == 0) {
      _logger.detail(
        'Patched xctestrun: added platform frameworks to '
        'UITargetAppEnvironmentVariables.DYLD_FRAMEWORK_PATH',
      );
    } else {
      _logger.warn(
        'Failed to patch xctestrun DYLD_FRAMEWORK_PATH: '
        '${setResult.stdErr}',
      );
    }
  }

  // TODO: The path should be joined using platform-specific separator.
  // https://github.com/leancodepl/patrol/issues/1980
  Future<String> xcTestRunPath({
    required bool real,
    required String scheme,
    required String sdkVersion,
    bool absolutePath = true,
  }) async {
    final targetPlatform = real ? 'iphoneos' : 'iphonesimulator';
    final glob = Glob('${scheme}_*$targetPlatform$sdkVersion*.xctestrun');

    var root = 'build/ios_integ/Build/Products';
    if (absolutePath) {
      root = '${_rootDirectory.absolute.path}/$root';
    }
    _logger.detail('Looking for .xctestrun matching ${glob.pattern} at $root');
    final files = await glob.listFileSystem(_fs, root: root).toList();
    if (files.isEmpty) {
      final cause = 'No .xctestrun file was found at $root';
      throwToolExit(cause);
    }

    _logger.detail(
      'Found ${files.length} match(es), the first one will be used',
    );
    for (final file in files) {
      _logger.detail('Found ${file.absolute.path}');
    }

    if (absolutePath) {
      return files.first.absolute.path;
    }
    return files.first.path;
  }

  /// [timestamp] (milliseconds since UNIX epoch) is required for the generation
  /// of unique path for the results bundle.
  String resultBundlePath({required int timestamp}) {
    return _fs
        .file(
          join(_rootDirectory.path, 'build', 'ios_results_$timestamp.xcresult'),
        )
        .absolute
        .path;
  }

  Future<String> getSdkVersion({required bool real}) async {
    // See the versions yourself:
    //
    // $ xcodebuild -showsdks -json | jq '.[] | {sdkVersion, platform} | select(.platform=="iphoneos")'
    // $ xcodebuild -showsdks -json | jq '.[] | {sdkVersion, platform} | select(.platform=="iphonesimulator")'

    final processResult = await _processManager.run([
      'xcodebuild',
      '-showsdks',
      '-json',
    ], runInShell: true);

    String? sdkVersion;
    String? platform;
    final jsonOutput = jsonDecode(processResult.stdOut) as List<dynamic>;
    for (final sdkJson in jsonOutput) {
      final sdk = sdkJson as Map<String, dynamic>;
      if (real && sdk['platform'] == 'iphonesimulator') {
        sdkVersion = sdk['sdkVersion'] as String;
        platform = sdk['platform'] as String;
        break;
      }

      if (!real && sdk['platform'] == 'iphonesimulator') {
        sdkVersion = sdk['sdkVersion'] as String;
        platform = sdk['platform'] as String;
        break;
      }
    }

    if (sdkVersion == null) {
      throw Exception('xcodebuild: could not find SDK version');
    }

    _logger.detail('Assuming SDK version $sdkVersion for $platform');
    return sdkVersion;
  }

  Future<String> getInstalledAppsEnvVariable(String deviceId) async {
    final processResult = await _processManager.run([
      'xcrun',
      'simctl',
      'listapps',
      deviceId,
    ], runInShell: true);

    const lineSplitter = LineSplitter();
    final ids = lineSplitter
        .convert(processResult.stdOut)
        .where((line) => line.contains('CFBundleIdentifier ='))
        .map((e) => e.substring(e.indexOf('"') + 1, e.lastIndexOf('"')))
        .toList();

    return jsonEncode(ids);
  }

  static const _runnerTarget = 'RunnerUITests';

  /// What the runner target needs so that every test, passing or failing,
  /// leaves a screen recording in the `.xcresult`.
  static const _recordingSettings = {
    'SystemAttachmentLifetime': 'keepAlways',
    'PreferredScreenCaptureFormat': 'screenRecording',
  };

  /// Writes a copy of [xctestRunPath] next to it (so `__TESTROOT__` still
  /// resolves) in which XCTest records every test and keeps the recordings of
  /// passing tests too. Returns the copy's path, or `null` when the original
  /// already does that or the copy couldn't be made.
  ///
  /// xcodebuild generates the xctestrun with `SystemAttachmentLifetime =
  /// deleteOnSuccess`, and a project's test plan can also set `keepNever` or
  /// a screenshot capture format. The original is a reusable build artifact
  /// (`test-without-building`), so it is never edited. The name doesn't match
  /// the glob in [xcTestRunPath], so a copy left by a killed run is ignored.
  @visibleForTesting
  Future<String?> writeRecordingXcTestRun(
    String xctestRunPath, {
    required int timestamp,
  }) async {
    final plist = await _readPlist(xctestRunPath);
    if (plist == null) {
      _logger.warn(
        'Could not read the xctestrun; only failing tests will have a video.',
      );
      return null;
    }
    final targets = _runnerTargets(plist);
    if (targets.isEmpty) {
      _logger.warn(
        'Could not find $_runnerTarget in the xctestrun; only failing tests '
        'will have a video.',
      );
      return null;
    }

    final commands = [
      for (final (keyPath, target) in targets)
        for (final MapEntry(:key, :value) in _recordingSettings.entries)
          if (!target.containsKey(key))
            'Add :$keyPath:$key string $value'
          else if (target[key] != value)
            'Set :$keyPath:$key $value',
    ];
    if (commands.isEmpty) {
      return null;
    }

    final original = _fs.file(xctestRunPath);
    final copy = original.parent.childFile(
      'patrol_record_video_$timestamp.xctestrun',
    );
    try {
      original.copySync(copy.path);
    } on FileSystemException catch (err) {
      _logger.warn(
        'Failed to copy the xctestrun for video recording; only failing '
        'tests will have a video: $err',
      );
      _deleteQuietly(copy.path);
      return null;
    }
    final result = await _processManager.run([
      '/usr/libexec/PlistBuddy',
      for (final command in commands) ...['-c', command],
      copy.path,
    ], runInShell: true);
    if (result.exitCode != 0) {
      _logger.warn(
        'Failed to patch the xctestrun for video recording; only failing '
        'tests will have a video: ${result.stdErr}',
      );
      _deleteQuietly(copy.path);
      return null;
    }
    _logger.detail(
      'Recording xctestrun: ${copy.path} (${commands.join('; ')})',
    );
    return copy.path;
  }

  /// The plist at [path] as JSON, or `null` when it can't be read.
  Future<Map<String, dynamic>?> _readPlist(String path) async {
    final result = await _processManager.run([
      'plutil',
      '-convert',
      'json',
      '-o',
      '-',
      path,
    ], runInShell: true);
    if (result.exitCode != 0) {
      return null;
    }
    try {
      final json = jsonDecode(result.stdOut);
      return json is Map<String, dynamic> ? json : null;
    } on FormatException {
      return null;
    }
  }

  /// PlistBuddy key paths and contents of the runner target: top-level in a
  /// format-1 xctestrun, one per test configuration in format 2 (schemes with
  /// a test plan), where targets live under `TestConfigurations[*].TestTargets`.
  List<(String, Map<String, dynamic>)> _runnerTargets(
    Map<String, dynamic>? plist,
  ) {
    if (plist == null) {
      return const [];
    }
    final formatOne = plist[_runnerTarget];
    if (formatOne is Map<String, dynamic>) {
      return [(_runnerTarget, formatOne)];
    }
    final configs = plist['TestConfigurations'];
    if (configs is! List) {
      return const [];
    }
    return [
      for (final (c, config) in configs.indexed)
        if (config is Map<String, dynamic> && config['TestTargets'] is List)
          for (final (t, target) in (config['TestTargets'] as List).indexed)
            if (target is Map<String, dynamic> &&
                target['BlueprintName'] == _runnerTarget)
              ('TestConfigurations:$c:TestTargets:$t', target),
    ];
  }

  /// Whether xcresulttool can `export attachments` (Xcode 16+). Assumed when
  /// the Xcode version can't be read.
  Future<bool> _canExportAttachments() async {
    try {
      final result = await _processManager.run([
        'xcodebuild',
        '-version',
      ], runInShell: true);
      final major = RegExp(r'Xcode (\d+)').firstMatch(result.stdOut)?.group(1);
      return major == null || int.parse(major) >= 16;
    } catch (err) {
      _logger.detail('Could not read the Xcode version: $err');
      return true;
    }
  }

  void _deleteQuietly(String path) {
    try {
      _fs.file(path).deleteSync();
    } on FileSystemException catch (err) {
      _logger.detail('Failed to delete $path: $err');
    }
  }

  /// The 8-byte PNG file signature.
  static const _pngMagic = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

  /// `ftyp` - the ISO base media file type box, at byte 4 of every .mp4.
  static const _isoMediaMagic = [0x66, 0x74, 0x79, 0x70];

  /// Prefix that Patrol puts on the names of the screenshots it attaches
  /// (failure and on-demand), so they can be told apart from XCTest's own
  /// automatic attachments during extraction.
  static const _patrolAttachmentPrefix = 'patrol_';

  /// `xcresulttool` suggests `<name>_<n>_<UUID>.<ext>` for an attachment named
  /// `<name>`; this matches the part it adds.
  static final _exportNameSuffix = RegExp(
    r'_\d+_[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}(\.\w+)?$',
  );

  /// Extracts the native artifacts of the run from the [xcresultPath] bundle:
  /// screenshots into [screenshotsOutputDir] (per-test subdirectories) when it
  /// is given, and per-test screen recordings into
  /// [VideoRecordingConfig.outputDirectory] when [videoConfig] is given. Returns
  /// the paths of the saved videos. Best-effort: never throws.
  ///
  /// On iOS both ride inside the `.xcresult` that xcodebuild writes on the
  /// host, so this works identically for simulators and physical devices -
  /// there is no on-device pull step (unlike Android). The bundle is exported
  /// once and the attachments are split by kind from the manifest.
  @visibleForTesting
  Future<List<String>> extractAttachments({
    required String xcresultPath,
    String? screenshotsOutputDir,
    VideoRecordingConfig? videoConfig,
    String deviceId = '',
    VideoSavedCallback? onVideoSaved,
  }) async {
    try {
      final screenshotsDir = screenshotsOutputDir == null
          ? null
          : _rootDirectory.childDirectory(screenshotsOutputDir);
      // Start clean, even with no bundle to read: a previous run's screenshots
      // must not pass for this run's.
      if (screenshotsDir != null && screenshotsDir.existsSync()) {
        screenshotsDir.deleteSync(recursive: true);
      }

      final xcresult = _fs.directory(xcresultPath);
      if (!xcresult.existsSync()) {
        _logger.detail(
          'No .xcresult bundle at $xcresultPath; '
          'skipping attachment extraction.',
        );
        return const [];
      }

      // Next to the bundle, so videos can be moved out rather than copied.
      final exportDir = xcresult.parent.createTempSync(
        'patrol_ios_attachments_',
      );
      try {
        final result = await _processManager.run([
          'xcrun',
          'xcresulttool',
          'export',
          'attachments',
          '--path',
          xcresult.absolute.path,
          '--output-path',
          exportDir.path,
        ], runInShell: true);

        if (result.exitCode != 0) {
          // Older xcresulttool (pre-Xcode 16) lacks `export attachments`.
          const message =
              'Could not export screenshots/recordings from the .xcresult '
              'bundle. This requires Xcode 16 or newer';
          final details =
              '$message (xcresulttool exit code ${result.exitCode}).';
          // Screenshots are extracted on every run, so only warn when the user
          // asked for something: a video.
          if (videoConfig != null) {
            _logger.warn(details);
          } else {
            _logger.detail(details);
          }
          return const [];
        }

        final manifestFile = exportDir.childFile('manifest.json');
        final manifest = manifestFile.existsSync()
            ? jsonDecode(manifestFile.readAsStringSync())
            : null;

        if (screenshotsDir != null) {
          final saved = _copyScreenshotsFromExport(
            manifest: manifest,
            exportDir: exportDir,
            destination: screenshotsDir,
          );
          if (saved > 0) {
            _logger.info('Screenshots saved to ${screenshotsDir.path}');
          } else {
            _logger.detail('No screenshots were captured during the run.');
          }
        }

        if (videoConfig != null) {
          // Not wiped first: like Android, every run adds timestamped files.
          final saved = _copyVideosFromExport(
            manifest: manifest,
            exportDir: exportDir,
            destination: _rootDirectory.childDirectory(
              videoConfig.outputDirectory,
            ),
            config: videoConfig,
            deviceId: deviceId,
            dartNamesBySelector: _dartNamesBySelector(),
            onVideoSaved: onVideoSaved,
          );
          if (saved.isEmpty) {
            _logger.warn('No screen recordings were found in the .xcresult.');
          }
          return saved;
        }
        return const [];
      } finally {
        exportDir.deleteSync(recursive: true);
      }
    } catch (err) {
      _logger.warn('Failed to extract attachments from the .xcresult: $err');
      return const [];
    }
  }

  /// Moves XCTest's per-test screen recordings listed in [manifest] from
  /// [exportDir] into [destination], named like the Android recordings
  /// (`patrol_<test>_<device>_<timestamp>.mp4`). Returns the saved paths.
  ///
  /// A recording is an attachment exported as `.mp4` (XCTest uses `.mp4` on
  /// simulators and devices alike). Its `isAssociatedWithFailure` is `false`
  /// even when the test failed, so it is not consulted. The magic check drops
  /// the 60-byte "pending attachment" stub XCTest leaves for a killed session.
  List<String> _copyVideosFromExport({
    required Object? manifest,
    required Directory exportDir,
    required Directory destination,
    required VideoRecordingConfig config,
    required String deviceId,
    Map<String, String> dartNamesBySelector = const {},
    VideoSavedCallback? onVideoSaved,
  }) {
    if (manifest is! List) {
      return const [];
    }

    final saved = <String>[];
    for (final testEntry in manifest.whereType<Map<String, dynamic>>()) {
      final testId = testEntry['testIdentifier'] as String? ?? 'unknown';
      final attachments = testEntry['attachments'];
      if (attachments is! List) {
        continue;
      }

      for (final attachment in attachments.whereType<Map<String, dynamic>>()) {
        final fileName = attachment['exportedFileName'] as String?;
        if (fileName == null) {
          continue;
        }
        if (!fileName.toLowerCase().endsWith('.mp4')) {
          continue;
        }

        final source = exportDir.childFile(fileName);
        if (!source.existsSync() ||
            !_hasMagic(source, _isoMediaMagic, offset: 4)) {
          continue;
        }

        final testName = _dartTestName(testId, dartNamesBySelector);
        final base = config
            .generateVideoFilename(deviceId: deviceId, testName: testName)
            .replaceAll(RegExp(r'\.mp4$'), '');
        var target = destination.childFile('$base.mp4');
        // Same millisecond, same test - append an index rather than overwrite.
        for (var i = 1; target.existsSync(); i++) {
          target = destination.childFile('${base}_$i.mp4');
        }
        destination.createSync(recursive: true);
        try {
          _moveFile(source, target);
        } on FileSystemException catch (err) {
          // E.g. a name over the file system's limit; keep the other videos.
          _logger.warn(
            'Failed to save the video recording for test "$testName": $err',
          );
          continue;
        }
        saved.add(target.path);
        onVideoSaved?.call(testName: testName, videoPath: target.path);
        _logger.detail(
          'Video recording saved for test "$testName": ${target.path}',
        );
      }
    }
    return saved;
  }

  /// Copies the Patrol-attached and failure PNG attachments listed in
  /// [manifest] from [exportDir] into [destination], grouped per test. Returns
  /// the number of screenshots saved.
  int _copyScreenshotsFromExport({
    required Object? manifest,
    required Directory exportDir,
    required Directory destination,
  }) {
    if (manifest is! List) {
      return 0;
    }

    var saved = 0;
    // Distinct test ids can sanitize to the same name; keep their files apart.
    final dirNameByTestId = <String, String>{};
    final nextIndexByFile = <String, int>{};
    for (final testEntry in manifest.whereType<Map<String, dynamic>>()) {
      final testId = testEntry['testIdentifier'] as String? ?? 'unknown';
      final attachments = testEntry['attachments'];
      if (attachments is! List) {
        continue;
      }

      for (final attachment in attachments.whereType<Map<String, dynamic>>()) {
        final fileName = attachment['exportedFileName'] as String?;
        if (fileName == null) {
          continue;
        }
        final suggestedName =
            attachment['suggestedHumanReadableName'] as String? ?? 'screenshot';
        final name = suggestedName.replaceFirst(_exportNameSuffix, '');
        final isFailure =
            attachment['isAssociatedWithFailure'] as bool? ?? false;
        final isPatrol = name.startsWith(_patrolAttachmentPrefix);
        if (!isFailure && !isPatrol) {
          continue;
        }

        final source = exportDir.childFile(fileName);
        if (!source.existsSync() || !_hasMagic(source, _pngMagic)) {
          continue;
        }

        final dirName = dirNameByTestId.putIfAbsent(
          testId,
          () => _uniqueName(_sanitize(testId), dirNameByTestId.values),
        );
        // Counted per name, so the number only tells repeats of a tag apart.
        final fileStem = _sanitize(name);
        final index = nextIndexByFile.update(
          '$dirName/$fileStem',
          (index) => index + 1,
          ifAbsent: () => 0,
        );
        final testDir = destination.childDirectory(dirName)
          ..createSync(recursive: true);
        source.copySync(testDir.childFile('${fileStem}_$index.png').path);
        saved++;
      }
    }
    return saved;
  }

  /// The Dart test name behind an xcresult [testId], in the `<file> <test>`
  /// shape the log reader reports on Android, so recordings of the same test
  /// get the same file name on both platforms.
  ///
  /// Static runner: `<class>/<method>`, a generated selector that is looked up
  /// in the build-time manifest. Runtime runner: `<class>/<file>+<test+name>`
  /// (`+` for spaces, `__PLUS__` for a literal `+`), where the name itself may
  /// contain `/`. Unknown selectors fall back to everything after the class.
  String _dartTestName(String testId, Map<String, String> dartNamesBySelector) {
    final parts = testId.split('/');
    if (parts.length >= 2) {
      final selector = '${parts[parts.length - 2]}/${parts.last}';
      final dartName = dartNamesBySelector[selector];
      if (dartName != null) {
        return dartName;
      }
    }
    final method = parts.length > 1 ? parts.skip(1).join('/') : testId;
    return method.replaceAll('+', ' ').replaceAll('__PLUS__', '+');
  }

  /// `<class>/<method>` selector -> Dart test name for every test in the
  /// build-time manifest. Empty for the runtime runner, and when the manifest
  /// is missing or can't be read (e.g. left by another patrol version).
  Map<String, String> _dartNamesBySelector() {
    if (!_isStaticRunner) {
      return const {};
    }
    try {
      final manifest = TestManifest.loadFromBuild(_rootDirectory);
      if (manifest == null) {
        return const {};
      }
      final names = generatePerFileTestNames(manifest.tests);
      return {
        for (var i = 0; i < names.length; i++)
          names[i].selector: manifest.tests[i].dartName,
      };
    } catch (err) {
      _logger.detail('Could not read the test manifest: $err');
      return const {};
    }
  }

  /// Renames [source] to [target], copying when they're on different volumes.
  void _moveFile(File source, File target) {
    try {
      source.renameSync(target.path);
    } on FileSystemException {
      source.copySync(target.path);
    }
  }

  /// Whether [file] has the [magic] bytes at [offset].
  bool _hasMagic(File file, List<int> magic, {int offset = 0}) {
    final raf = file.openSync();
    try {
      raf.setPositionSync(offset);
      final header = raf.readSync(magic.length);
      if (header.length < magic.length) {
        return false;
      }
      for (var i = 0; i < magic.length; i++) {
        if (header[i] != magic[i]) {
          return false;
        }
      }
      return true;
    } finally {
      raf.closeSync();
    }
  }

  /// Makes [value] safe to use as a single path segment.
  String _sanitize(String value) {
    return value.replaceAll(RegExp('[^A-Za-z0-9._-]+'), '_');
  }

  /// Returns [name], with a numeric suffix when it is already in [taken].
  String _uniqueName(String name, Iterable<String> taken) {
    var candidate = name;
    for (var i = 2; taken.contains(candidate); i++) {
      candidate = '${name}_$i';
    }
    return candidate;
  }
}
