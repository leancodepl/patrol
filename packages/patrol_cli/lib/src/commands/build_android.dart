import 'dart:async';

import 'package:meta/meta.dart';
import 'package:path/path.dart' show join;
import 'package:patrol_cli/src/analytics/analytics.dart';
import 'package:patrol_cli/src/android/android_test_backend.dart';
import 'package:patrol_cli/src/android/android_test_layout.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/extensions/core.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/commands/dart_define_utils.dart';
import 'package:patrol_cli/src/compatibility_checker/compatibility_checker.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/crossplatform/test_discovery_mode.dart';
import 'package:patrol_cli/src/dart_defines_reader.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart' show BuildMode;
import 'package:patrol_cli/src/pubspec_reader.dart';
import 'package:patrol_cli/src/runner/patrol_command.dart';
import 'package:patrol_cli/src/test_bundler.dart';
import 'package:patrol_cli/src/test_finder.dart';

class BuildAndroidCommand extends PatrolCommand {
  BuildAndroidCommand({
    required this._testFinderFactory,
    required this._testBundler,
    required this._dartDefinesReader,
    required this._pubspecReader,
    required this._androidTestBackend,
    required this._analytics,
    required this._logger,
    required this._compatibilityChecker,
  }) {
    usesTargetOption();
    usesBuildModeOption();
    usesFlavorOption();
    usesDartDefineOption();
    usesDartDefineFromFileOption();
    usesLabelOption();
    usesPortOptions();
    usesTagsOption();
    usesExcludeTagsOption();
    usesCheckCompatibilityOption();

    usesUninstallOption();
    usesBuildNameOption();
    usesBuildNumberOption();

    usesAndroidOptions();
    usesAppNameOption();
    usesEmitTestManifestOption();

    argParser.addFlag(
      'develop',
      negatable: false,
      help:
          'Build the APKs for a `patrol develop --use-prebuilt-apks` session '
          'on another machine: bundles only the single --target in develop '
          'mode (Hot Restart enabled) instead of the full test bundle. The '
          'bundled test is a placeholder - it is replaced on the first Hot '
          'Restart.',
    );
    usesKernelOnlyOption();
  }

  final TestFinderFactory _testFinderFactory;
  final TestBundler _testBundler;
  final DartDefinesReader _dartDefinesReader;
  final PubspecReader _pubspecReader;
  final AndroidTestBackend _androidTestBackend;
  final CompatibilityChecker _compatibilityChecker;

  final Analytics _analytics;
  final Logger _logger;

  @override
  String get name => 'android';

  @override
  String? get docsName => 'build';

  @override
  String get description => 'Build app for integration testing on Android.';

  @override
  Future<int> run() async {
    unawaited(
      _analytics.sendCommand(
        FlutterVersion.fromCLI(flutterCommand),
        'build_android',
      ),
    );

    final config = _pubspecReader.read();
    final testDirectory = config.testDirectory;
    final testFileSuffix = config.testFileSuffix;

    // Check compatibility between CLI and package versions
    if (boolArg('check-compatibility')) {
      final patrolVersion = _pubspecReader.getPatrolVersion();
      await _compatibilityChecker.checkVersionsCompatibilityForBuild(
        patrolVersion: patrolVersion,
      );
    }

    final testFinder = _testFinderFactory.create(testDirectory);
    final excludes = stringsArg('exclude').toSet();

    final target = stringsArg('target');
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
    final develop = boolArg('develop');
    if (develop && targets.length != 1) {
      throwToolExit('--develop requires exactly one --target');
    }
    final kernelOnly = boolArg('kernel-only');
    if (kernelOnly && buildMode != BuildMode.debug) {
      throwToolExit('--kernel-only works only in debug mode');
    }
    if (boolArg('generate-bundle')) {
      if (develop) {
        _testBundler.createDevelopTestBundle(testDirectory, targets.single);
      } else {
        _testBundler.createTestBundle(
          testDirectory,
          targets,
          tags,
          excludeTags,
        );
      }
    }
    if (develop) {
      _testBundler.ensureEntrypoint(testDirectory);
    }
    final entrypoint = develop
        ? _testBundler.getEntrypointFile(testDirectory)
        : _testBundler.getBundledTestFile(testDirectory);

    final flavor = stringArg('flavor') ?? config.android.flavor;
    if (flavor != null) {
      _logger.detail('Received Android flavor: $flavor');
    }

    final buildName = stringArg('build-name');
    if (buildName != null) {
      _logger.detail('Received build name: $buildName');
    }

    final buildNumber = stringArg('build-number');
    if (buildNumber != null) {
      _logger.detail('Received build number: $buildNumber');
    }

    final packageName = stringArg('package-name') ?? config.android.packageName;
    final appName = stringArg('app-name') ?? config.android.appName;

    final displayLabel = boolArg('label');
    final uninstall = boolArg('uninstall');
    final noTreeShakeIcons = boolArg('no-tree-shake-icons');

    final customDartDefines = {
      ..._dartDefinesReader.fromFile(),
      ..._dartDefinesReader.fromCli(args: stringsArg('dart-define')),
    };
    // In develop mode mirror DevelopService's internal defines: the baked
    // kernel must run in Hot Restart mode so the native runner keeps the app
    // alive for `flutter attach` instead of driving tests over RPC.
    final internalDartDefines = develop
        ? {
            'PATROL_APP_PACKAGE_NAME': packageName,
            'PATROL_ANDROID_APP_NAME': appName,
            'INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE': 'false',
            'PATROL_TEST_LABEL_ENABLED': displayLabel.toString(),
            'PATROL_TEST_DIRECTORY': config.testDirectory,
            'PATROL_SCREENSHOT_ON_FAILURE': 'false',
            'PATROL_HOT_RESTART': 'true',
            'PATROL_TEST_SERVER_PORT': super.testServerPort.toString(),
            'PATROL_APP_SERVER_PORT': super.appServerPort.toString(),
          }.withNullsRemoved()
        : {
            'PATROL_WAIT': defaultWait.toString(),
            'PATROL_APP_PACKAGE_NAME': packageName,
            'PATROL_ANDROID_APP_NAME': appName,
            'PATROL_TEST_LABEL_ENABLED': displayLabel.toString(),
            'PATROL_TEST_DIRECTORY': config.testDirectory,
            'PATROL_SCREENSHOT_ON_FAILURE': config.screenshotOnFailure
                .toString(),
            'INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE': 'false',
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
      testLayout: _androidTestBackend.detectTestLayout(),
      // A --develop build bundles one target for a hot-restart session, which
      // runs through runtime discovery.
      emitTestManifest: resolveEmitTestManifest(
        targetPlatform: TargetPlatform.android,
        flag: optionalBoolArg('emit-test-manifest'),
        pubspecValue: config.emitTestManifest,
        testDirectory: config.projectTestDirectory,
        logger: _logger,
        defaultValue: !develop,
      ),
    );

    if (kernelOnly && androidOpts.emitTestManifest) {
      throwToolExit(
        '--kernel-only works only with runtime discovery '
        '(--no-emit-test-manifest)',
      );
    }

    try {
      if (kernelOnly) {
        final kernel = await _androidTestBackend.buildKernel(androidOpts);
        _logger.info('${kernel.path} (app.dill)');
      } else {
        await _androidTestBackend.build(androidOpts);
        printApkPaths(
          flavor: flavor,
          buildMode: buildMode.androidName,
          testLayout: androidOpts.testLayout,
        );
      }
    } catch (err, st) {
      _logger
        ..err('$err')
        ..detail('$st')
        ..err(defaultFailureMessage);
      rethrow;
    } finally {
      if (develop) {
        _testBundler.deleteEntrypointProxy(testDirectory);
      }
    }

    return 0;
  }

  @visibleForTesting
  /// Prints the paths to the APKs for the app under test and the test instrumentation app.
  ///
  /// [flavor] is the flavor of the app under test.
  /// [buildMode] is the build mode of the app under test.
  void printApkPaths({
    String? flavor,
    required String buildMode,
    required AndroidTestLayout testLayout,
  }) {
    // Standard Android APK output paths (relative to project root)
    final baseApkPath = join('build', 'app', 'outputs', 'apk');

    final String flavorPath;
    final String apkPrefix;

    if (flavor != null) {
      flavorPath = join(baseApkPath, flavor, buildMode.toLowerCase());
      apkPrefix = 'app-$flavor-${buildMode.toLowerCase()}';
    } else {
      flavorPath = join(baseApkPath, buildMode.toLowerCase());
      apkPrefix = 'app-${buildMode.toLowerCase()}';
    }

    final appApkPath = join(flavorPath, '$apkPrefix.apk');

    final selfInstrumenting = testLayout == AndroidTestLayout.selfInstrumenting;
    final testBaseApkPath = selfInstrumenting
        ? join('build', 'patrolTest', 'outputs', 'apk')
        : join('build', 'app', 'outputs', 'apk', 'androidTest');
    final prefix = selfInstrumenting ? 'patrolTest' : 'app';
    final suffix = selfInstrumenting ? '' : '-androidTest';
    final testApkPrefix = flavor == null
        ? '$prefix-${buildMode.toLowerCase()}'
        : '$prefix-$flavor-${buildMode.toLowerCase()}';
    final String testApkPath;
    if (flavor != null) {
      testApkPath = join(
        testBaseApkPath,
        flavor,
        buildMode.toLowerCase(),
        '$testApkPrefix$suffix.apk',
      );
    } else {
      testApkPath = join(
        testBaseApkPath,
        buildMode.toLowerCase(),
        '$testApkPrefix$suffix.apk',
      );
    }

    _logger
      ..info('$appApkPath (app under test)')
      ..info('$testApkPath (test instrumentation app)');
  }
}
