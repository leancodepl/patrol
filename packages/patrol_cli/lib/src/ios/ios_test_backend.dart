import 'dart:async';
import 'dart:convert';
import 'dart:io' show Process;

import 'package:dispose_scope/dispose_scope.dart';
import 'package:file/file.dart';
import 'package:glob/glob.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' show join;
import 'package:patrol_cli/src/analytics/analytics.dart' show cleanJsonResult;
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/base/process.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/crossplatform/flutter_tool.dart'
    show getObservationUrl;
import 'package:patrol_cli/src/crossplatform/kernel_assembler.dart';
import 'package:patrol_cli/src/crossplatform/patrol_build_environment.dart';
import 'package:patrol_cli/src/crossplatform/test_manifest.dart';
import 'package:patrol_cli/src/crossplatform/test_manifest_generator.dart';
import 'package:patrol_cli/src/crossplatform/video_recording_config.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_host_server.dart';
import 'package:patrol_cli/src/ios/ios_video_recording_manager.dart';
import 'package:patrol_cli/src/ios/simulator_hinge.dart';
import 'package:patrol_cli/src/ios/xcode_test_codegen.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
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

  /// Compiles only the Dart kernel the app built from [options] would hold,
  /// without Xcode, so it also runs on Linux.
  ///
  /// [dartDefines] are the `--dart-define`s merged with the ones from
  /// `--dart-define-from-file`. [appVersion] is pubspec's `version`, which
  /// `flutter build ios` falls back to without a build name or number.
  Future<File> buildKernel(
    IOSAppOptions options, {
    required Map<String, String> dartDefines,
    required String? appVersion,
  }) async {
    final outputDir = kernelOutputDirectory(_rootDirectory, 'ios');
    final versionParts = appVersion?.split('+');
    late File kernel;
    await _disposeScope.run((scope) async {
      final flutterVersionDefines = await _flutterVersionDartDefines(
        options.flutter.command,
      );
      kernel = await assembleKernel(
        options.toKernelAssembleInvocation(
          outputDir: outputDir.path,
          dartDefines: {
            ...dartDefines,
            'FLUTTER_BUILD_NAME':
                ?(options.flutter.buildName ?? versionParts?.first),
            'FLUTTER_BUILD_NUMBER':
                ?(options.flutter.buildNumber ??
                versionParts?.elementAtOrNull(1)),
            ...flutterVersionDefines,
          },
        ),
        outputDir: outputDir,
        rootDirectory: _rootDirectory,
        processManager: _processManager,
        logger: _logger,
        scope: scope,
      );
    });
    return kernel;
  }

  /// The defines `flutter build` adds to every build to expose the Flutter
  /// SDK's version at runtime.
  Future<Map<String, String>> _flutterVersionDartDefines(
    FlutterCommand command,
  ) async {
    final result = await _processManager.run([
      command.executable,
      ...command.arguments,
      '--no-version-check',
      '--suppress-analytics',
      '--version',
      '--machine',
    ], runInShell: true);
    if (result.exitCode != 0) {
      throwToolExit('`$command --version` exited with code ${result.exitCode}');
    }
    final version = jsonDecode(cleanJsonResult(result)) as Map<String, dynamic>;
    String short(String revision) =>
        revision.length > 10 ? revision.substring(0, 10) : revision;
    return {
      'FLUTTER_VERSION': version['frameworkVersion'] as String,
      'FLUTTER_CHANNEL': version['channel'] as String,
      'FLUTTER_GIT_URL': version['repositoryUrl'] as String,
      'FLUTTER_FRAMEWORK_REVISION': short(
        version['frameworkRevision'] as String,
      ),
      'FLUTTER_ENGINE_REVISION': short(version['engineRevision'] as String),
      'FLUTTER_DART_VERSION': version['dartSdkVersion'] as String,
    };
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
    if (!_runnerFile.existsSync() || !_usesStaticRunner(_runnerFile)) {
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
  }) async {
    final onlyTesting = onlyTests.isNotEmpty
        ? _resolveOnlyTesting(onlyTests)
        : _generatedClassSelectors();
    await _disposeScope.run((scope) async {
      // Create video recording manager if enabled
      IOSVideoRecordingManager? videoRecordingManager;
      if (videoConfig?.enabled ?? false) {
        videoRecordingManager = IOSVideoRecordingManager(
          processManager: _processManager,
          rootDirectory: _rootDirectory,
          logger: _logger,
          config: videoConfig!,
          device: device,
          scope: scope,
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

      final reportPath = resultBundlePath(
        timestamp: DateTime.now().millisecondsSinceEpoch,
      );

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
                  videoRecordingManager?.wrapOnLogEntry(onLogEntry) ??
                  onLogEntry,
            )
            ..listen()
            ..startTimer();

      final subject = '${options.description} on ${device.description}';
      final task = _logger.task('Running $subject');

      final sdkVersion = await getSdkVersion(real: device.real);
      final process =
          await _processManager.start(
              options.testWithoutBuildingInvocation(
                device,
                xcTestRunPath: await xcTestRunPath(
                  real: device.real,
                  scheme: options.scheme,
                  sdkVersion: sdkVersion,
                ),
                resultBundlePath: reportPath,
                onlyTesting: onlyTesting,
                staticRunner:
                    _runnerFile.existsSync() && _usesStaticRunner(_runnerFile),
              ),
              runInShell: true,
              environment: {
                ..._platform.environment,
                'TEST_RUNNER_PATROL_TEST_PORT': options.testServerPort
                    .toString(),
                'TEST_RUNNER_PATROL_APP_PORT': options.appServerPort.toString(),
                if (hostServer != null)
                  'TEST_RUNNER_PATROL_HOST_PORT': hostServer.port.toString(),
                if (interruptible) 'TEST_RUNNER_PATROL_DEVELOP': '1',
              },
              workingDirectory: _rootDirectory.childDirectory('ios').path,
            )
            ..disposedBy(_disposeScope);
      process.listenStdOut((l) => _logger.detail('\t$l')).disposedBy(scope);
      process.listenStdErr((l) => _logger.detail('\t$l')).disposedBy(scope);

      final exitCode = await process.exitCode;
      patrolLogReader.stopTimer();
      processLogs.kill();

      // Cleanup video recording manager
      await videoRecordingManager?.dispose();

      // Extract native screenshots (failure and on-demand) from the .xcresult.
      // Runs whether tests passed or failed - before the exit-code check below
      // that throws on failure - so failing runs still yield their screenshots.
      // Not gated on `screenshot_on_failure`: on-demand captures need it too.
      // Skipped in develop, which reuses the bundle across hot restarts.
      if (!interruptible && screenshotsOutputDir != null) {
        await extractScreenshots(
          xcresultPath: reportPath,
          outputDir: screenshotsOutputDir,
        );
      }

      // Don't print the summary in develop
      if (!interruptible) {
        _logger.info(patrolLogReader.summary);
        final recordingSummary = videoRecordingManager?.recordingSummary;
        if (recordingSummary != null) {
          _logger.info(recordingSummary);
        }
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

  /// The 8-byte PNG file signature.
  static const _pngMagic = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

  /// Prefix that Patrol puts on the names of the screenshots it attaches
  /// (failure and on-demand), so they can be told apart from XCTest's own
  /// automatic attachments during extraction.
  static const _patrolAttachmentPrefix = 'patrol_';

  /// `xcresulttool` suggests `<name>_<n>_<UUID>.<ext>` for an attachment named
  /// `<name>`; this matches the part it adds.
  static final _exportNameSuffix = RegExp(
    r'_\d+_[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}(\.\w+)?$',
  );

  /// Extracts native screenshots captured during the run from the [xcresultPath]
  /// bundle into [outputDir], organized per test. Best-effort: never throws.
  ///
  /// On iOS the screenshots ride inside the `.xcresult` that xcodebuild writes
  /// on the host, so this works identically for simulators and physical devices
  /// - there is no on-device pull step (unlike Android). We export every
  /// attachment, then keep only PNG images that are either associated with a
  /// test failure or were attached by Patrol (name prefixed with `patrol_`).
  @visibleForTesting
  Future<void> extractScreenshots({
    required String xcresultPath,
    required String outputDir,
  }) async {
    try {
      final destination = _rootDirectory.childDirectory(outputDir);
      // Start clean, even with no bundle to read: a previous run's screenshots
      // must not pass for this run's.
      if (destination.existsSync()) {
        destination.deleteSync(recursive: true);
      }

      final xcresult = _fs.directory(xcresultPath);
      if (!xcresult.existsSync()) {
        _logger.detail(
          'No .xcresult bundle at $xcresultPath; '
          'skipping screenshot extraction.',
        );
        return;
      }

      final exportDir = _fs.systemTempDirectory.createTempSync(
        'patrol_ios_screenshots',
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
          _logger.detail(
            'Could not export screenshots from the .xcresult bundle '
            '(xcresulttool exit code ${result.exitCode}). This requires '
            'Xcode 16 or newer.',
          );
          return;
        }

        final manifestFile = exportDir.childFile('manifest.json');
        if (!manifestFile.existsSync()) {
          _logger.detail('No screenshots were captured during the run.');
          return;
        }

        final saved = _copyScreenshotsFromExport(
          manifest: jsonDecode(manifestFile.readAsStringSync()),
          exportDir: exportDir,
          destination: destination,
        );

        if (saved > 0) {
          _logger.info('Screenshots saved to ${destination.path}');
        } else {
          _logger.detail('No screenshots were captured during the run.');
        }
      } finally {
        exportDir.deleteSync(recursive: true);
      }
    } catch (err) {
      _logger.warn('Failed to extract screenshots from the .xcresult: $err');
    }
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
        if (!source.existsSync() || !_isPng(source)) {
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

  bool _isPng(File file) {
    final raf = file.openSync();
    try {
      final header = raf.readSync(_pngMagic.length);
      if (header.length < _pngMagic.length) {
        return false;
      }
      for (var i = 0; i < _pngMagic.length; i++) {
        if (header[i] != _pngMagic[i]) {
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
