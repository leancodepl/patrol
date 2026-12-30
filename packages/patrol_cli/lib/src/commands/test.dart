import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, FileMode;

import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:patrol_cli/src/analytics/analytics.dart';
import 'package:patrol_cli/src/android/android_test_backend.dart';
import 'package:patrol_cli/src/android/android_test_layout.dart';
import 'package:patrol_cli/src/base/extensions/core.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/commands/dart_define_utils.dart';
import 'package:patrol_cli/src/compatibility_checker/compatibility_checker.dart';
import 'package:patrol_cli/src/coverage/coverage_mode.dart';
import 'package:patrol_cli/src/coverage/coverage_tool.dart';
import 'package:patrol_cli/src/coverage/web_coverage_tool.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/crossplatform/test_discovery_mode.dart';
import 'package:patrol_cli/src/crossplatform/test_target_picker.dart';
import 'package:patrol_cli/src/crossplatform/video_recording_config.dart';
import 'package:patrol_cli/src/dart_defines_reader.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/linux/linux_test_backend.dart';
import 'package:patrol_cli/src/macos/macos_test_backend.dart';
import 'package:patrol_cli/src/pubspec_reader.dart';
import 'package:patrol_cli/src/runner/bare_target.dart';
import 'package:patrol_cli/src/runner/patrol_command.dart';
import 'package:patrol_cli/src/test_bundler.dart';
import 'package:patrol_cli/src/test_finder.dart';
import 'package:patrol_cli/src/web/web_test_backend.dart';
import 'package:patrol_cli/src/windows/windows_app_options.dart';
import 'package:patrol_cli/src/windows/windows_test_backend.dart';
import 'package:patrol_log/patrol_log.dart';

class TestCommand extends PatrolCommand {
  TestCommand({
    required this._deviceFinder,
    required this._testFinderFactory,
    required this._testBundler,
    required this._dartDefinesReader,
    required this._compatibilityChecker,
    required this._pubspecReader,
    required this._androidTestBackend,
    required this._iosTestBackend,
    required MacOSTestBackend macOSTestBackend,
    required this._webTestBackend,
    required this._windowsTestBackend,
    required this._linuxTestBackend,
    required this._coverageTool,
    required this._webCoverageTool,
    required this._testTargetPicker,
    required this._analytics,
    required this._logger,
  }) : _macosTestBackend = macOSTestBackend {
    usesTargetOption(pickable: true);
    usesDeviceOption();
    usesBuildModeOption();
    usesFlavorOption();
    usesDartDefineOption();
    usesDartDefineFromFileOption();
    usesLabelOption();
    usesPortOptions();
    usesTagsOption();
    usesExcludeTagsOption();
    useCoverageOptions();
    usesShowFlutterLogs();
    usesHideTestSteps();
    usesClearTestSteps();
    usesCheckCompatibilityOption();
    usesBuildNameOption();
    usesBuildNumberOption();

    usesUninstallOption();

    usesAppNameOption();
    usesAndroidOptions();
    usesIOSOptions();
    usesVideoRecordingOptions();
    usesEmitTestManifestOption();

    usesWeb();

    argParser.addOption(
      resultsFileOption,
      hide: true,
      help:
          'Appends every test and error entry of the run to this file, one '
          'JSON object per line, as the run reports it.',
      valueHelp: 'path',
    );
  }

  /// The option a `patrol mcp` suite run reads its results through.
  static const resultsFileOption = 'results-file';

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
  final WindowsTestBackend _windowsTestBackend;
  final LinuxTestBackend _linuxTestBackend;
  final CoverageTool _coverageTool;
  final WebCoverageTool _webCoverageTool;
  final TestTargetPicker _testTargetPicker;

  final Analytics _analytics;
  final Logger _logger;

  @override
  String get name => 'test';

  @override
  String get description => 'Run integration tests.';

  @override
  Future<int> run() async {
    unawaited(
      _analytics.sendCommand(FlutterVersion.fromCLI(flutterCommand), name),
    );

    final config = _pubspecReader.read();
    final testDirectory = config.testDirectory;
    final testFileSuffix = config.testFileSuffix;

    final testFinder = _testFinderFactory.create(testDirectory);
    final excludes = stringsArg('exclude').toSet();

    final target = [
      ...stringsArg('target'),
      if (boolArg(pickTargetsFlag))
        ...await _testTargetPicker.pick([
          for (final testFile in testFinder.findAllTests(
            excludes: excludes,
            testFileSuffix: testFileSuffix,
          ))
            p.relative(testFile),
        ]),
    ];
    final targets = target.isNotEmpty
        ? testFinder.findTests(target, testFileSuffix, excludes)
        : testFinder.findAllTests(
            excludes: excludes,
            testFileSuffix: testFileSuffix,
          );

    _logger.detail('Received ${targets.length} test target(s)');
    for (final t in targets) {
      _logger.detail('Received test target: $t');
    }

    final tags = stringArg('tags');
    final excludeTags = stringArg('exclude-tags');
    if (tags != null) {
      _logger.detail('Received tag(s): $tags');
    }
    if (excludeTags != null) {
      _logger.detail('Received exclude tag(s): $excludeTags');
    }

    final androidFlavor = stringArg('flavor') ?? config.android.flavor;
    final iosFlavor = stringArg('flavor') ?? config.ios.flavor;
    final macosFlavor = stringArg('flavor') ?? config.macos.flavor;
    if (androidFlavor != null) {
      _logger.detail('Received Android flavor: $androidFlavor');
    }
    if (iosFlavor != null) {
      _logger.detail('Received iOS flavor: $iosFlavor');
    }
    if (macosFlavor != null) {
      _logger.detail('Received macOS flavor: $macosFlavor');
    }

    final buildName = stringArg('build-name');
    if (buildName != null) {
      _logger.detail('Received build name: $buildName');
    }

    final buildNumber = stringArg('build-number');
    if (buildNumber != null) {
      _logger.detail('Received build number: $buildNumber');
    }

    final wantDevices = stringsArg('device');
    final bundledDevice = switch (wantDevices) {
      [final name] => Device.bundledForTest(name),
      _ => null,
    };

    final devices = bundledDevice != null
        ? [bundledDevice]
        : await _deviceFinder.find(wantDevices, flutterCommand: flutterCommand);

    _logger.detail('Received ${devices.length} device(s) to run on');
    for (final device in devices) {
      _logger.detail('Received device: ${device.name} (${device.id})');
    }

    if (devices.length > 1) {
      // TODO: Throw an error when running on more than 1 device
      _logger.warn('''
Running on multiple devices is deprecated and will be removed in the future.
See https://github.com/leancodepl/patrol/issues/1316 to learn more.
''');
    }

    final device = devices.single;
    final isWeb = device.targetPlatform == TargetPlatform.web;

    final emitTestManifest = resolveEmitTestManifest(
      targetPlatform: device.targetPlatform,
      flag: optionalBoolArg('emit-test-manifest'),
      pubspecValue: config.emitTestManifest,
      testDirectory: config.projectTestDirectory,
      logger: _logger,
      setupProblem: switch (device.targetPlatform) {
        TargetPlatform.iOS => _iosTestBackend.discoverySetupProblem(),
        TargetPlatform.macOS => _macosTestBackend.discoverySetupProblem(),
        _ => null,
      },
    );
    warnIfEmitTestManifestOnWeb(
      targetPlatform: device.targetPlatform,
      flag: optionalBoolArg('emit-test-manifest'),
      logger: _logger,
    );

    // Validate that flavors are not used with web platform
    if (isWeb && stringArg('flavor') != null) {
      _logger.err(
        'Flavors are not supported for web platform. Please remove the --flavor flag.',
      );
      return 1;
    }

    final entrypoint = _testBundler.getBundledTestFile(
      testDirectory,
      web: isWeb,
    );
    if (boolArg('generate-bundle')) {
      _testBundler.createTestBundle(
        testDirectory,
        targets,
        tags,
        excludeTags,
        web: isWeb,
      );
    }

    if (boolArg('check-compatibility')) {
      await _compatibilityChecker.checkVersionsCompatibility(
        flutterCommand: flutterCommand,
        targetPlatform: device.targetPlatform,
      );
    }

    final packageName = stringArg('package-name') ?? config.android.packageName;
    final bundleId = stringArg('bundle-id') ?? config.ios.bundleId;
    final macosBundleId = stringArg('bundle-id') ?? config.macos.bundleId;
    final appName = stringArg('app-name');
    final androidAppName = appName ?? config.android.appName;
    final iosAppName = appName ?? config.ios.appName;
    final macosAppName = appName ?? config.macos.appName;

    final displayLabel = boolArg('label');
    final uninstall = boolArg('uninstall');
    final noTreeShakeIcons = boolArg('no-tree-shake-icons');
    final coverageEnabled = boolArg('coverage');

    // Coverage collection finds the Dart VM service through `flutter logs`,
    // which doesn't support Linux desktop.
    if (coverageEnabled && device.targetPlatform == TargetPlatform.linux) {
      _logger.err('Coverage is not supported on Linux yet.');
      return 1;
    }

    final coverageMode = switch ((coverageEnabled, isWeb)) {
      (false, _) => CoverageMode.none,
      (true, false) => CoverageMode.vm,
      (true, true) => CoverageMode.web,
    };

    if (coverageMode != CoverageMode.none && buildMode.name != 'debug') {
      _logger.err(
        'Coverage requires a debug build. '
        'Please remove the --${buildMode.name} flag.',
      );
      return 1;
    }

    // Windows launches the exe directly; the VM collector never attaches.
    if (coverageMode == CoverageMode.vm &&
        device.targetPlatform == TargetPlatform.windows) {
      _logger.err(
        'VM coverage is not supported on Windows yet. '
        'Please remove the --coverage flag.',
      );
      return 1;
    }

    final coverageWorkspace = boolArg('coverage-workspace');
    final ignoreGlobs = stringsArg('coverage-ignore').map(Glob.new).toSet();
    final coveragePackagesRegExps = stringsArg('coverage-package');
    final coveragePackages = switch ((
      coveragePackagesRegExps.length,
      coverageWorkspace,
    )) {
      // No --coverage-package and no --coverage-workspace: fall back to
      // the current package only.
      (0, false) => {RegExp(config.flutterPackageName)},
      // --coverage-workspace alone: rely entirely on workspace members.
      (0, true) => const <RegExp>{},
      _ => coveragePackagesRegExps.map(RegExp.new).toSet(),
    };

    final customDartDefines = {
      ..._dartDefinesReader.fromFile(),
      ..._dartDefinesReader.fromCli(args: stringsArg('dart-define')),
    };
    final internalDartDefines = {
      'PATROL_APP_PACKAGE_NAME': packageName,
      'PATROL_APP_BUNDLE_ID': bundleId,
      'PATROL_MACOS_APP_BUNDLE_ID': macosBundleId,
      'PATROL_ANDROID_APP_NAME': androidAppName,
      'PATROL_IOS_APP_NAME': iosAppName,
      'PATROL_MACOS_APP_NAME': macosAppName,
      'INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE': 'false',
      'PATROL_TEST_LABEL_ENABLED': displayLabel.toString(),
      'PATROL_TEST_DIRECTORY': config.testDirectory,
      'PATROL_SCREENSHOT_ON_FAILURE': config.screenshotOnFailure.toString(),
      if (device.targetPlatform != TargetPlatform.web) ...{
        'PATROL_TEST_SERVER_PORT': super.testServerPort.toString(),
        'PATROL_APP_SERVER_PORT': super.appServerPort.toString(),
      },
      if (device.targetPlatform == TargetPlatform.windows)
        'PATROL_HOST': '127.0.0.1',
      'COVERAGE_ENABLED': (coverageMode == CoverageMode.vm).toString(),
    }.withNullsRemoved();

    final dartDefines = {...customDartDefines, ...internalDartDefines};

    _logger.detail(
      'Received ${dartDefines.length} --dart-define(s) '
      '(${customDartDefines.length} custom, ${internalDartDefines.length} internal)',
    );
    for (final dartDefine in customDartDefines.entries) {
      _logger.detail('Received custom --dart-define: ${dartDefine.key}');
    }
    for (final dartDefine in internalDartDefines.entries) {
      _logger.detail(
        'Received internal --dart-define: ${dartDefine.key}=${dartDefine.value}',
      );
    }

    final dartDefineFromFilePaths = stringsArg('dart-define-from-file');

    final mergedDartDefines = mergeDartDefines(
      dartDefineFromFilePaths,
      dartDefines,
      _dartDefinesReader,
    );

    final flavor = switch (device.targetPlatform) {
      TargetPlatform.android => androidFlavor,
      TargetPlatform.iOS => iosFlavor,
      TargetPlatform.macOS => macosFlavor,
      // Linux has no pubspec config, so the flavor comes only from --flavor.
      TargetPlatform.linux => stringArg('flavor'),
      _ => null,
    };

    final flutterOpts = FlutterAppOptions(
      command: flutterCommand,
      target: entrypoint.path,
      flavor: flavor,
      buildMode: buildMode,
      dartDefines: mergedDartDefines,
      dartDefineFromFilePaths: dartDefineFromFilePaths,
      buildName: buildName,
      buildNumber: buildNumber,
      noTreeShakeIcons: noTreeShakeIcons,
    );

    final androidOpts = AndroidAppOptions(
      flutter: flutterOpts,
      packageName: packageName,
      appServerPort: super.appServerPort,
      testServerPort: super.testServerPort,
      uninstall: uninstall,
      testLayout: device.targetPlatform == TargetPlatform.android
          ? _androidTestBackend.detectTestLayout()
          : AndroidTestLayout.inApp,
      emitTestManifest: emitTestManifest,
    );

    final iosOpts = IOSAppOptions(
      flutter: flutterOpts,
      bundleId: bundleId,
      scheme: buildMode.createScheme(iosFlavor),
      configuration: buildMode.createConfiguration(iosFlavor),
      simulator: !device.real,
      osVersion: stringArg('ios') ?? 'latest',
      appServerPort: super.appServerPort,
      testServerPort: super.testServerPort,
      fullIsolation: boolArg('full-isolation'),
      clearIOSPermissions: boolArg('clear-permissions'),
      screenshotOnFailure: config.screenshotOnFailure,
      emitTestManifest: emitTestManifest,
    );

    final macosOpts = MacOSAppOptions(
      flutter: flutterOpts,
      scheme: buildMode.createScheme(macosFlavor),
      configuration: buildMode.createConfiguration(macosFlavor),
      appServerPort: super.appServerPort,
      testServerPort: super.testServerPort,
      emitTestManifest: emitTestManifest,
    );

    final linuxOpts = LinuxAppOptions(
      flutter: flutterOpts,
      appServerPort: super.appServerPort,
    );

    final webCoverageDataDir = coverageMode == CoverageMode.web
        ? (await _webCoverageTool.prepareDataDirectory()).path
        : null;

    final webOpts = WebAppOptions(
      flutter: flutterOpts,
      resultsDir: stringArg('web-results-dir'),
      reportDir: stringArg('web-report-dir'),
      retries: intArg('web-retries'),
      video: stringArg('web-video'),
      timeout: intArg('web-timeout'),
      workers: intArg('web-workers'),
      reporter: stringArg('web-reporter'),
      locale: stringArg('web-locale'),
      timezone: stringArg('web-timezone'),
      colorScheme: stringArg('web-color-scheme'),
      geolocation: stringArg('web-geolocation'),
      permissions: stringArg('web-permissions'),
      userAgent: stringArg('web-user-agent'),
      viewport: stringArg('web-viewport'),
      globalTimeout: intArg('web-global-timeout'),
      shard: stringArg('web-shard'),
      headless: optionalBoolArg('web-headless'),
      webPort: intArg('web-port'),
      serverTimeout: intArg('web-server-timeout'),
      browserArgs: stringArg('web-browser-args'),
      channel: stringArg('web-channel'),
      executablePath: stringArg('web-executable-path'),
      slowMo: intArg('web-slow-mo'),
      chromiumSandbox: optionalBoolArg('web-chromium-sandbox'),
      downloadsPath: stringArg('web-downloads-path'),
      ignoreDefaultArgs: stringArg('web-ignore-default-args'),
      proxy: stringArg('web-proxy'),
      browserTimeout: intArg('web-browser-timeout'),
      tracesDir: stringArg('web-traces-dir'),
      bypassCsp: optionalBoolArg('web-bypass-csp'),
      ignoreHttpsErrors: optionalBoolArg('web-ignore-https-errors'),
      offline: optionalBoolArg('web-offline'),
      httpCredentials: stringArg('web-http-credentials'),
      extraHttpHeaders: stringArg('web-extra-http-headers'),
      screenshot: stringArg('web-screenshot'),
      trace: stringArg('web-trace'),
      storageState: stringArg('web-storage-state'),
      acceptDownloads: optionalBoolArg('web-accept-downloads'),
      coverageDir: webCoverageDataDir,
    );

    final windowsOpts = WindowsAppOptions(
      flutter: flutterOpts,
      appServerPort: super.appServerPort,
      testServerPort: super.testServerPort,
    );

    // No need to build web app for testing. It's done in the execute method.
    if (device.targetPlatform != TargetPlatform.web) {
      await _build(
        androidOpts,
        iosOpts,
        macosOpts,
        webOpts,
        windowsOpts,
        linuxOpts,
        device,
      );
    }

    await _preExecute(androidOpts, iosOpts, macosOpts, device, uninstall);

    if (coverageMode == CoverageMode.vm) {
      unawaited(
        _coverageTool.run(
          device: device,
          platform: device.targetPlatform,
          logger: _logger,
          ignoreGlobs: ignoreGlobs,
          flutterCommand: flutterCommand,
          includeWorkspacePackages: coverageWorkspace,
          packagesRegExps: coveragePackages,
        ),
      );
    }

    final allPassed = await _execute(
      flutterOpts,
      androidOpts,
      iosOpts,
      macosOpts,
      webOpts,
      windowsOpts,
      linuxOpts,
      uninstall: uninstall,
      device: device,
      showFlutterLogs: boolArg('show-flutter-logs'),
      hideTestSteps: boolArg('hide-test-steps'),
      clearTestSteps: boolArg('clear-test-steps'),
      testDirectory: testDirectory,
      screenshotsOutputDir:
          stringArg('screenshots-output-dir') ?? '$testDirectory/screenshots',
    );

    // Converted after the run, once the runner has written the raw JS coverage.
    // _execute signals failures via its return value, so failed runs still
    // produce a report.
    if (coverageMode == CoverageMode.web) {
      await _webCoverageTool.run(
        flutterPackageName: config.flutterPackageName,
        packagesRegExps: coveragePackages,
        includeWorkspacePackages: coverageWorkspace,
        ignoreGlobs: ignoreGlobs,
      );
    }

    return allPassed ? 0 : 1;
  }

  /// Uninstall the apps before running the tests.
  Future<void> _preExecute(
    AndroidAppOptions androidOpts,
    IOSAppOptions iosOpts,
    MacOSAppOptions macosOpts,
    Device device,
    bool uninstall,
  ) async {
    if (!uninstall) {
      return;
    }
    _logger.detail('Will uninstall apps before running tests');

    late Future<void> Function()? action;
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
      // No uninstall needed for macOS, web, Windows and Linux
    }

    try {
      await action?.call();
    } catch (_) {
      // ignore any failures, we don't care
    }
  }

  Future<void> _build(
    AndroidAppOptions androidOpts,
    IOSAppOptions iosOpts,
    MacOSAppOptions macosOpts,
    WebAppOptions webOpts,
    WindowsAppOptions windowsOpts,
    LinuxAppOptions linuxOpts,
    Device device,
  ) async {
    final buildAction = switch (device.targetPlatform) {
      TargetPlatform.android => () => _androidTestBackend.build(androidOpts),
      TargetPlatform.macOS => () => _macosTestBackend.build(macosOpts),
      TargetPlatform.iOS => () => _iosTestBackend.build(iosOpts),
      TargetPlatform.web => () => _webTestBackend.build(webOpts),
      TargetPlatform.windows => () => _windowsTestBackend.build(windowsOpts),
      TargetPlatform.linux => () => _linuxTestBackend.build(linuxOpts),
    };

    try {
      await buildAction();
    } catch (err, st) {
      _logger
        ..err('$err')
        ..detail('$st')
        ..err(defaultFailureMessage);
      rethrow;
    }
  }

  Future<bool> _execute(
    FlutterAppOptions flutterOpts,
    AndroidAppOptions android,
    IOSAppOptions ios,
    MacOSAppOptions macos,
    WebAppOptions web,
    WindowsAppOptions windows,
    LinuxAppOptions linux, {
    required bool uninstall,
    required Device device,
    required bool showFlutterLogs,
    required bool hideTestSteps,
    required bool clearTestSteps,
    required String testDirectory,
    required String screenshotsOutputDir,
  }) async {
    Future<void> Function() action;
    Future<void> Function()? finalizer;

    final videoConfig = VideoRecordingConfig(
      enabled: boolArg('record-video'),
      outputDirectory: stringArg('video-output-dir') ?? '$testDirectory/videos',
      size: stringArg('video-size'),
      bitRate: int.tryParse(stringArg('video-bit-rate') ?? ''),
    );

    final results = switch (stringArg(resultsFileOption)) {
      final path? => File(path).openSync(mode: FileMode.append),
      null => null,
    };
    // An entry can still arrive from a log reader after the run returns.
    var resultsClosed = false;
    void Function(Entry)? onLogEntry;
    if (results != null) {
      onLogEntry = (entry) {
        if (!resultsClosed && (entry is TestEntry || entry is ErrorEntry)) {
          results.writeStringSync('${jsonEncode(entry.toJson())}\n');
        }
      };
    }

    switch (device.targetPlatform) {
      case TargetPlatform.android:
        action = () => _androidTestBackend.execute(
          android,
          device,
          showFlutterLogs: showFlutterLogs,
          hideTestSteps: hideTestSteps,
          flavor: flutterOpts.flavor,
          clearTestSteps: clearTestSteps,
          onLogEntry: onLogEntry,
          videoConfig: videoConfig,
          pullScreenshots: true,
          screenshotsOutputDir: screenshotsOutputDir,
        );
        if (uninstall) {
          finalizer = () => _androidTestBackend.uninstall(android, device);
        }
      case TargetPlatform.macOS:
        action = () => _macosTestBackend.execute(macos, device);
      case TargetPlatform.iOS:
        action = () => _iosTestBackend.execute(
          ios,
          device,
          showFlutterLogs: showFlutterLogs,
          hideTestSteps: hideTestSteps,
          clearTestSteps: clearTestSteps,
          onLogEntry: onLogEntry,
          videoConfig: videoConfig,
          screenshotsOutputDir: screenshotsOutputDir,
        );
        final bundleId = ios.bundleId;
        if (bundleId != null && uninstall) {
          finalizer = () => _iosTestBackend.uninstall(
            appId: bundleId,
            flavor: ios.flutter.flavor,
            device: device,
          );
        }
      case TargetPlatform.web:
        action = () => _webTestBackend.execute(
          web,
          device,
          showFlutterLogs: showFlutterLogs,
          hideTestSteps: hideTestSteps,
          clearTestSteps: clearTestSteps,
          onLogEntry: onLogEntry,
        );
      case TargetPlatform.windows:
        action = () => _windowsTestBackend.execute(windows, device);
      case TargetPlatform.linux:
        action = () => _linuxTestBackend.execute(
          linux,
          device,
          showFlutterLogs: showFlutterLogs,
          hideTestSteps: hideTestSteps,
          clearTestSteps: clearTestSteps,
        );
    }

    var allPassed = true;
    try {
      await action();
    } catch (err, st) {
      _logger
        ..err('$err')
        ..detail('$st')
        ..err(defaultFailureMessage);
      allPassed = false;
    } finally {
      resultsClosed = true;
      results?.closeSync();
      try {
        await finalizer?.call();
      } catch (err) {
        _logger.err('Failed to call finalizer: $err');
        rethrow;
      }
    }

    return allPassed;
  }

  void useCoverageOptions() {
    argParser
      ..addFlag(
        'coverage',
        help:
            'Generate coverage. On the web, reports only covered/uncovered '
            'lines, without the per-line hit counts available on other '
            'platforms.',
      )
      ..addFlag(
        'coverage-workspace',
        help:
            'Include every package declared under the top-level `workspace:` '
            'key of the resolved pubspec.yaml in the coverage report. '
            'Has no effect outside a Pub workspace. Can be combined with '
            '--coverage-package.',
      )
      ..addMultiOption(
        'coverage-ignore',
        help: 'Exclude files from coverage using glob patterns.',
      )
      ..addMultiOption(
        'coverage-package',
        help:
            'A regular expression matching packages names '
            'to include in the coverage report (if coverage is enabled). '
            'If unset, matches the current package name.',
        valueHelp: 'package-name-regexp',
        splitCommas: false,
      );
  }
}
