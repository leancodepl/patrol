import 'dart:async';

import 'package:meta/meta.dart';
import 'package:path/path.dart' show join;
import 'package:patrol_cli/src/analytics/analytics.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/extensions/core.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/commands/dart_define_utils.dart';
import 'package:patrol_cli/src/compatibility_checker/compatibility_checker.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/crossplatform/test_discovery_mode.dart';
import 'package:patrol_cli/src/dart_defines_reader.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/pubspec_reader.dart';
import 'package:patrol_cli/src/runner/patrol_command.dart';
import 'package:patrol_cli/src/test_bundler.dart';
import 'package:patrol_cli/src/test_finder.dart';

class BuildIOSCommand extends PatrolCommand {
  BuildIOSCommand({
    required this._testFinderFactory,
    required this._testBundler,
    required this._dartDefinesReader,
    required this._pubspecReader,
    required this._iosTestBackend,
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
    usesBuildNameOption();
    usesBuildNumberOption();

    usesIOSOptions();
    usesAppNameOption();
    argParser.addFlag(
      'simulator',
      help: 'Build for simulator instead of real device.',
    );
    usesEmitTestManifestOption();
    usesKernelOnlyOption();
  }

  final TestFinderFactory _testFinderFactory;
  final TestBundler _testBundler;
  final DartDefinesReader _dartDefinesReader;
  final PubspecReader _pubspecReader;
  final IOSTestBackend _iosTestBackend;
  final CompatibilityChecker _compatibilityChecker;

  final Analytics _analytics;
  final Logger _logger;

  @override
  String get name => 'ios';

  @override
  String? get docsName => 'build';

  @override
  String get description => 'Build app for integration testing on iOS.';

  @override
  Future<int> run() async {
    unawaited(
      _analytics.sendCommand(
        FlutterVersion.fromCLI(flutterCommand),
        'build_ios',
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
    final kernelOnly = boolArg('kernel-only');
    if (kernelOnly && buildMode != BuildMode.debug) {
      throwToolExit('--kernel-only works only in debug mode');
    }
    if (boolArg('generate-bundle')) {
      _testBundler.createTestBundle(testDirectory, targets, tags, excludeTags);
    }
    final entrypoint = _testBundler.getBundledTestFile(testDirectory);

    final flavor = stringArg('flavor') ?? config.ios.flavor;
    if (flavor != null) {
      _logger.detail('Received iOS flavor: $flavor');
    }

    final buildName = stringArg('build-name');
    if (buildName != null) {
      _logger.detail('Received build name: $buildName');
    }

    final buildNumber = stringArg('build-number');
    if (buildNumber != null) {
      _logger.detail('Received build number: $buildNumber');
    }

    final bundleId = stringArg('bundle-id') ?? config.ios.bundleId;
    final appName = stringArg('app-name') ?? config.ios.appName;

    final displayLabel = boolArg('label');

    final noTreeShakeIcons = boolArg('no-tree-shake-icons');

    final customDartDefines = {
      ..._dartDefinesReader.fromFile(),
      ..._dartDefinesReader.fromCli(args: stringsArg('dart-define')),
    };
    final internalDartDefines = {
      'PATROL_WAIT': defaultWait.toString(),
      'PATROL_APP_BUNDLE_ID': bundleId,
      'PATROL_IOS_APP_NAME': appName,
      'PATROL_TEST_LABEL_ENABLED': displayLabel.toString(),
      'PATROL_TEST_DIRECTORY': config.testDirectory,
      'PATROL_SCREENSHOT_ON_FAILURE': config.screenshotOnFailure.toString(),
      'INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE': 'false',
      'PATROL_TEST_SERVER_PORT': super.testServerPort.toString(),
      'PATROL_APP_SERVER_PORT': super.appServerPort.toString(),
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

    final flutterOpts = FlutterAppOptions(
      command: flutterCommand,
      target: entrypoint.path,
      flavor: flavor,
      buildMode: buildMode,
      dartDefines: dartDefines,
      dartDefineFromFilePaths: dartDefineFromFilePaths,
      buildName: buildName,
      buildNumber: buildNumber,
      noTreeShakeIcons: noTreeShakeIcons,
    );

    final iosOpts = IOSAppOptions(
      flutter: flutterOpts,
      scheme: flutterOpts.buildMode.createScheme(flavor),
      configuration: flutterOpts.buildMode.createConfiguration(flavor),
      simulator: boolArg('simulator'),
      osVersion: stringArg('ios') ?? 'latest',
      appServerPort: super.appServerPort,
      testServerPort: super.testServerPort,
      fullIsolation: boolArg('full-isolation'),
      clearIOSPermissions: boolArg('clear-permissions'),
      screenshotOnFailure: config.screenshotOnFailure,
      emitTestManifest: resolveEmitTestManifest(
        targetPlatform: TargetPlatform.iOS,
        flag: optionalBoolArg('emit-test-manifest'),
        pubspecValue: config.emitTestManifest,
        testDirectory: config.projectTestDirectory,
        logger: _logger,
        setupProblem: _iosTestBackend.discoverySetupProblem(),
      ),
    );

    if (!iosOpts.simulator && iosOpts.fullIsolation) {
      throwToolExit('Full isolation is only supported on iOS Simulator');
    }

    if (kernelOnly && iosOpts.emitTestManifest) {
      throwToolExit(
        '--kernel-only works only with runtime discovery '
        '(--no-emit-test-manifest)',
      );
    }

    try {
      if (kernelOnly) {
        final kernel = await _iosTestBackend.buildKernel(
          iosOpts,
          dartDefines: mergeDartDefines(
            dartDefineFromFilePaths,
            dartDefines,
            _dartDefinesReader,
          ),
          appVersion: _pubspecReader.getAppVersion(),
          defaultFlavor: _pubspecReader.getDefaultFlavor(),
        );
        _logger.info('${kernel.path} (app.dill)');
      } else {
        await _iosTestBackend.build(iosOpts);
        printBinaryPaths(
          simulator: iosOpts.simulator,
          buildMode: flutterOpts.buildMode.xcodeName,
        );
        await _printXcTestRunPath(
          simulator: iosOpts.simulator,
          scheme: iosOpts.scheme,
        );
      }
    } catch (err, st) {
      _logger
        ..err('$err')
        ..detail('$st')
        ..err(defaultFailureMessage);
      rethrow;
    }

    return 0;
  }

  @visibleForTesting
  /// Prints the paths to the binary files for the app under test and the test instrumentation app.
  ///
  /// [simulator] is a boolean indicating whether the build is for a simulator.
  /// [buildMode] is the build mode of the app under test.
  void printBinaryPaths({required bool simulator, required String buildMode}) {
    // print path for 2 apps that live in build/ios_integ/Build/Products

    final testRoot = join('build', 'ios_integ', 'Build', 'Products');
    final buildDir = simulator
        ? join(testRoot, '$buildMode-iphonesimulator')
        : join(testRoot, '$buildMode-iphoneos');

    final appPath = join(buildDir, 'Runner.app');
    final testAppPath = join(buildDir, 'RunnerUITests-Runner.app');

    _logger
      ..info('$appPath (app under test)')
      ..info('$testAppPath (test instrumentation app)');
  }

  Future<void> _printXcTestRunPath({
    required bool simulator,
    required String scheme,
  }) async {
    final sdkVersion = await _iosTestBackend.getSdkVersion(real: !simulator);
    final xcTestRunPath = await _iosTestBackend.xcTestRunPath(
      real: !simulator,
      scheme: scheme,
      sdkVersion: sdkVersion,
    );

    _logger.info('$xcTestRunPath (xctestrun file)');
  }
}
