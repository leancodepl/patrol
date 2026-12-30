import 'dart:async';
import 'dart:convert';
import 'dart:io' show Process, ProcessSignal;

import 'package:collection/collection.dart';
import 'package:dispose_scope/dispose_scope.dart' hide ProcessDisposed;
import 'package:file/file.dart';
import 'package:glob/glob.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' show join;
import 'package:patrol_cli/src/analytics/analytics.dart' show cleanJsonResult;
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/base/process.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/crossplatform/executed_tests_check.dart';
import 'package:patrol_cli/src/crossplatform/flutter_tool.dart'
    show getObservationUrl;
import 'package:patrol_cli/src/crossplatform/flutter_version_at_least.dart';
import 'package:patrol_cli/src/crossplatform/kernel_assembler.dart';
import 'package:patrol_cli/src/crossplatform/log_reader_output.dart';
import 'package:patrol_cli/src/crossplatform/patrol_build_environment.dart';
import 'package:patrol_cli/src/crossplatform/test_manifest.dart';
import 'package:patrol_cli/src/crossplatform/test_manifest_generator.dart';
import 'package:patrol_cli/src/crossplatform/video_recording_config.dart';
import 'package:patrol_cli/src/crossplatform/video_recording_manager.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_host_server.dart';
import 'package:patrol_cli/src/ios/ios_video_recording_manager.dart';
import 'package:patrol_cli/src/ios/simulator_hinge.dart';
import 'package:patrol_cli/src/ios/xcode_runner_setup.dart';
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
    required this._processManager,
    required this._platform,
    required this._fs,
    required this._rootDirectory,
    required DisposeScope parentDisposeScope,
    required this._logger,
  }) : _disposeScope = DisposeScope() {
    _disposeScope.disposedBy(parentDisposeScope);
  }

  static const _xcodebuildInterrupted = -15;

  final ProcessManager _processManager;
  final NativePlatform _platform;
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

      await _prepareTestDiscovery(options, scope);

      // flutter build ios --config-only

      var flutterBuildKilled = false;
      process =
          await _processManager.start(
              options.toFlutterBuildInvocation(options.flutter.buildMode),
              runInShell: true,
            )
            // `flutter build` has exit code 0 on SIGINT.
            ..disposedByTree(scope, onKill: () => flutterBuildKilled = true)
            ..listenStdOut((l) => _logger.info('\t$l')).disposedBy(scope)
            ..listenStdErr((l) => _logger.err('\t$l')).disposedBy(scope);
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
            ..disposedByTree(scope);
      process.listenStdOut((l) => _logger.detail('\t$l')).disposedBy(scope);
      process.listenStdErr((l) => _logger.err('\t$l')).disposedBy(scope);
      exitCode = await process.exitCode;
      if (exitCode == 0) {
        task.complete('Completed building $subject');
        _runnerSetup.recordBuild(emitTestManifest: options.emitTestManifest);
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

  XcodeRunnerSetup get _runnerSetup => XcodeRunnerSetup.ios(
    fs: _fs,
    rootDirectory: _rootDirectory,
    logger: _logger,
  );

  /// Compiles only the Dart kernel the app built from [options] would hold,
  /// without Xcode, so it also runs on Linux.
  ///
  /// [dartDefines] are the `--dart-define`s merged with the ones from
  /// `--dart-define-from-file`. [appVersion] is pubspec's `version`, which
  /// `flutter build ios` falls back to without a build name or number, and
  /// [defaultFlavor] is pubspec's `flutter: default-flavor`, which it falls
  /// back to without a flavor.
  Future<File> buildKernel(
    IOSAppOptions options, {
    required Map<String, String> dartDefines,
    required String? appVersion,
    required String? defaultFlavor,
  }) async {
    final outputDir = kernelOutputDirectory(_rootDirectory, 'ios');
    return await assembleKernel(
      options.toKernelAssembleInvocation(
        outputDir: outputDir.path,
        defaultFlavor: defaultFlavor,
        dartDefines: {
          ...dartDefines,
          ...await _flutterDartDefines(options.flutter, appVersion: appVersion),
        },
      ),
      outputDir: outputDir,
      rootDirectory: _rootDirectory,
      processManager: _processManager,
      logger: _logger,
    );
  }

  /// Compiles only the `App.framework` the release build for physical devices
  /// from [options] would hold, without `xcodebuild`. It isn't signed.
  ///
  /// The other parameters are the ones [buildKernel] takes.
  Future<Directory> buildAppFramework(
    IOSAppOptions options, {
    required Map<String, String> dartDefines,
    required String? appVersion,
    required String? defaultFlavor,
  }) async {
    final outputDir = _rootDirectory
        .childDirectory('build')
        .childDirectory('patrol')
        .childDirectory('app_framework');
    if (outputDir.existsSync()) {
      outputDir.deleteSync(recursive: true);
    }
    outputDir.createSync(recursive: true);

    final sdk = await _processManager.run([
      'xcrun',
      ...['--sdk', 'iphoneos'],
      '--show-sdk-path',
    ], runInShell: true);
    if (sdk.exitCode != 0) {
      throwToolExit('Failed to find the iOS SDK: ${sdk.stdErr}');
    }

    await runFlutterAssemble(
      options.toAppFrameworkAssembleInvocation(
        outputDir: outputDir.path,
        sdkRoot: sdk.stdOut.trim(),
        sourceRoot: _rootDirectory.childDirectory('ios').path,
        defaultFlavor: defaultFlavor,
        dartDefines: {
          ...dartDefines,
          ...await _flutterDartDefines(options.flutter, appVersion: appVersion),
        },
      ),
      subject: 'App.framework',
      rootDirectory: _rootDirectory,
      processManager: _processManager,
      logger: _logger,
    );
    return outputDir.childDirectory('App.framework');
  }

  /// The defines `flutter build` adds to every build: the app's build name and
  /// number from Flutter 3.47, and the Flutter SDK's version.
  Future<Map<String, String>> _flutterDartDefines(
    FlutterAppOptions flutter, {
    required String? appVersion,
  }) async {
    final command = flutter.command;
    final versionParts = appVersion?.split('+');
    final buildName = flutter.buildName ?? versionParts?.first;
    final buildNumber = flutter.buildNumber ?? versionParts?.elementAtOrNull(1);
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
    final frameworkVersion = version['frameworkVersion'] as String;
    final repositoryUrl = version['repositoryUrl'] as String;
    // Flutter shortens a revision only when it is longer than 10 characters:
    // it is empty when git can't read the SDK's HEAD.
    String shortRevision(String revision) =>
        revision.length > 10 ? revision.substring(0, 10) : revision;
    return {
      if (flutterVersionAtLeast(frameworkVersion, '3.47.0')) ...{
        'FLUTTER_BUILD_NAME': ?buildName,
        'FLUTTER_BUILD_NUMBER': ?buildNumber,
      },
      'FLUTTER_VERSION': frameworkVersion,
      'FLUTTER_CHANNEL': version['channel'] as String,
      // Without a git remote, `--version --machine` says `unknown source`.
      // From 3.46 the build defines `null` then. Older versions read
      // `unknown source` back from the version file they cache.
      'FLUTTER_GIT_URL':
          repositoryUrl == 'unknown source' &&
              flutterVersionAtLeast(frameworkVersion, '3.46.0')
          ? 'null'
          : repositoryUrl,
      'FLUTTER_FRAMEWORK_REVISION': shortRevision(
        version['frameworkRevision'] as String,
      ),
      'FLUTTER_ENGINE_REVISION': shortRevision(
        version['engineRevision'] as String,
      ),
      'FLUTTER_DART_VERSION': version['dartSdkVersion'] as String,
    };
  }

  /// Why this project can't use build-time discovery on iOS, or null when it
  /// can: `RunnerUITests.m` has to `#include` the generated tests. Patrol never
  /// edits the file; the caller warns or fails with the lines to add.
  String? discoverySetupProblem() => _runnerSetup.discoverySetupProblem();

  /// Whether [runnerSource] pulls in `PatrolGeneratedTests.inc`.
  @visibleForTesting
  static bool includesGeneratedTests(String runnerSource) =>
      XcodeRunnerSetup.includesGeneratedTests(runnerSource);

  /// Runs build-time test discovery and generates the static XCTest methods,
  /// or resets them when [IOSAppOptions.emitTestManifest] is off, as the
  /// start of [build] does. `patrol test --reuse-build` runs it first, so the
  /// generated tests count in its check of the native inputs.
  ///
  /// Preparing drops the discovery mode of the last build, so this records it
  /// again for when that build is reused. A full build starts over.
  Future<void> prepareTestDiscovery(IOSAppOptions options) async {
    await _disposeScope.run((scope) => _prepareTestDiscovery(options, scope));
    _runnerSetup.recordBuild(emitTestManifest: options.emitTestManifest);
  }

  Future<void> _prepareTestDiscovery(
    IOSAppOptions options,
    DisposeScope scope,
  ) async {
    final runnerSetup = _runnerSetup
      ..prepareBuild(emitTestManifest: options.emitTestManifest);

    if (options.emitTestManifest) {
      final manifestPath = await TestManifestGenerator(
        processManager: _processManager,
        rootDirectory: _rootDirectory,
        logger: _logger,
      ).generate(options.flutter, scope, targetPlatform: TargetPlatform.iOS);
      if (manifestPath == null) {
        throwToolExit(
          'Build-time test discovery failed; fix the errors above, or pass '
          '--no-emit-test-manifest to use runtime discovery.',
        );
      }
      runnerSetup.generateTests(manifestPath);
    }
  }

  /// Whether the last build generated test classes, i.e. ran with build-time
  /// discovery.
  @visibleForTesting
  bool get hasGeneratedTests => _runnerSetup.hasGeneratedTests;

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

  static final _logStreamPid = RegExp(
    r'^\S+ \S+\s+0x[0-9a-f]+\s+\w+\s+0x[0-9a-f]+\s+(\d+)\s',
  );

  /// Whether [line] of a simulator's `log stream` comes from the app with
  /// [bundleId]. Every app on the simulator writes to that stream.
  ///
  /// A line without a PID, or a `launchctl list` that fails, lists no apps or
  /// outlives [timeout], gives true.
  @visibleForTesting
  Future<bool> isFromSimulatorApp(
    String line, {
    required String deviceId,
    required String bundleId,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final pid = _logStreamPid.firstMatch(line)?.group(1);
    if (pid == null) {
      return true;
    }
    final String list;
    try {
      // No shell: a kill must reach `xcrun` itself.
      final process = await _processManager.start([
        'xcrun',
        'simctl',
        'spawn',
        deviceId,
        'launchctl',
        'list',
      ]);
      final output = process.stdout.transform(utf8.decoder).join();
      unawaited(process.stderr.drain<void>());
      final exitCode = await process.exitCode.timeout(
        timeout,
        onTimeout: () {
          process.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      if (exitCode != 0) {
        _logger.detail('launchctl list on the simulator ended with $exitCode');
        return true;
      }
      list = await output;
    } on Exception catch (err) {
      _logger.detail('Could not list the apps on the simulator: $err');
      return true;
    }
    final apps = [
      for (final row in LineSplitter.split(list))
        if (row.split('\t') case [
          final appPid,
          _,
          final label,
        ] when label.startsWith('UIKitApplication:'))
          (pid: appPid, label: label),
    ];
    if (apps.isEmpty) {
      return true;
    }
    final app = apps.firstWhereOrNull(
      (app) => app.label.startsWith('UIKitApplication:$bundleId['),
    );
    return app?.pid == pid;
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
    String? productsRoot,
  }) async {
    // A develop session runs in the base runner class, whatever the mode.
    final onlyTesting = interruptible
        ? const <String>[]
        : _runnerSetup.onlyTestingFor(onlyTests);
    final executedTestsCheck = ExecutedTestsCheck.forRun(
      _rootDirectory,
      _logger,
      platform: TargetPlatform.iOS,
      emitTestManifest: options.emitTestManifest && hasGeneratedTests,
      interruptible: interruptible,
      onlyTests: onlyTests,
    );
    await _disposeScope.run((scope) async {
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
        );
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
            ..disposedByTree(scope);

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
          if (vmServiceUrl != null && onVmServiceUrl != null) {
            final bundleId = options.bundleId;
            if (device.real || bundleId == null) {
              onVmServiceUrl(vmServiceUrl);
            } else {
              unawaited(
                isFromSimulatorApp(
                  line,
                  deviceId: device.id,
                  bundleId: bundleId,
                ).then((ownApp) {
                  if (ownApp) {
                    onVmServiceUrl(vmServiceUrl);
                  } else {
                    _logger.detail(
                      'Ignored the Dart VM service URL of another app: '
                      '$vmServiceUrl',
                    );
                  }
                }),
              );
            }
          }

          onData(line);
        },
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

      final checkedOnLogEntry =
          executedTestsCheck?.wrapOnLogEntry(onLogEntry) ?? onLogEntry;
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
                  videoRecordingManager?.wrapOnLogEntry(checkedOnLogEntry) ??
                  checkedOnLogEntry,
            )
            ..listenThrough(_logger)
            ..startTimer();

      final subject = '${options.description} on ${device.description}';
      final task = _logger.task('Running $subject');

      final sdkVersion = await getSdkVersion(real: device.real);
      final xctestRunFile = await xcTestRunPath(
        real: device.real,
        scheme: options.scheme,
        sdkVersion: sdkVersion,
        productsRoot: productsRoot,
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
                  staticRunner: !interruptible && hasGeneratedTests,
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
              ..disposedByTree(_disposeScope);
        process
            .listenStdOut((l) {
              executedTestsCheck?.onRunnerOutput(l);
              _logger.detail('\t$l');
            })
            .disposedBy(scope);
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
      }

      if (exitCode == 0) {
        executedTestsCheck?.verifyTask(task, subject);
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

  /// Where `xcodebuild build-for-testing` writes the app, the UI test runner
  /// and the `.xctestrun`, relative to the project root.
  static const productsDirectoryPath = 'build/ios_integ/Build/Products';

  /// [productsRoot] overrides where to look, e.g. a `--reuse-build` copy.
  // TODO: The path should be joined using platform-specific separator.
  // https://github.com/leancodepl/patrol/issues/1980
  Future<String> xcTestRunPath({
    required bool real,
    required String scheme,
    required String sdkVersion,
    bool absolutePath = true,
    String? productsRoot,
  }) async {
    final targetPlatform = real ? 'iphoneos' : 'iphonesimulator';
    final glob = Glob('${scheme}_*$targetPlatform$sdkVersion*.xctestrun');

    var root = productsRoot ?? productsDirectoryPath;
    if (absolutePath && productsRoot == null) {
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
    if (!hasGeneratedTests) {
      return const {};
    }
    try {
      final manifest = TestManifest.loadFromBuild(
        _rootDirectory,
        platform: _runnerSetup.targetPlatform,
      );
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
