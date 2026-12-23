import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/report/report_config.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';

/// Adds global CLI flags (e.g. `--verbose`, `--flutter-command`) to [parser].
///
/// These flags live on the top-level runner in the CLI, but non-CLI callers
/// (e.g. the MCP server) need them on the same parser as command-level flags.
/// This function is the single source of truth for both paths.
void addGlobalFlags(ArgParser parser) {
  parser
    ..addOption(
      'flutter-command',
      help:
          'Command to use to run the Flutter CLI. Alternatively set the '
          'PATROL_FLUTTER_COMMAND environment variable.',
      valueHelp: 'fvm flutter',
    )
    ..addFlag('verbose', abbr: 'v', help: 'Print more logs.', negatable: false);
}

abstract class PatrolCommand extends Command<int> {
  /// Seconds to wait after the individual test case finishes executing.
  final defaultWait = 0;

  var _usesBuildOption = false;

  final _defaultTestServerPort = 8081;
  final _defaultAppServerPort = 8082;

  final defaultFailureMessage =
      'See the logs above to learn what happened. Also consider running with '
      "--verbose. If the logs still aren't useful, then it's a bug - please "
      'report it.';

  // Common options

  /// Defines common inputs for commands that build.
  ///
  /// A command that expects only one target but got more should throw.
  void usesTargetOption() {
    argParser
      ..addMultiOption(
        'target',
        aliases: ['targets'],
        abbr: 't',
        help: 'Integration test target to use as entrypoint.',
        valueHelp: 'patrol_test/app_test.dart',
      )
      ..addMultiOption(
        'exclude',
        aliases: ['excludes'],
        help: 'Integration test targets to exclude.',
        valueHelp: 'patrol_test/flaky_test.dart',
      )
      ..addFlag(
        'generate-bundle',
        defaultsTo: true,
        help: 'Whether to generate a bundled Dart test file.',
      );
  }

  /// A command that expects only one device but got more should throw.
  void usesDeviceOption() {
    argParser.addMultiOption(
      'device',
      aliases: ['devices'],
      abbr: 'd',
      help: 'Devices to run the tests on. If empty, the first device is used.',
      valueHelp: "all, emulator-5554, 'iPhone 14'",
    );
  }

  /// Registers only the build-mode selection flags. These pick the build mode
  /// *and* therefore which already-built artifacts are used, so commands that
  /// merely run prebuilt tests need them as well.
  void usesBuildModeSelectionOption() {
    _usesBuildOption = true;
    argParser
      ..addFlag(
        'debug',
        help: 'Build a debug version of your app (default mode)',
      )
      ..addFlag(
        'profile',
        help: 'Build a version of your app for performance profiling.',
      )
      ..addFlag('release', help: 'Build a release version of your app');
  }

  void usesBuildModeOption() {
    usesBuildModeSelectionOption();
    argParser.addFlag(
      'no-tree-shake-icons',
      help: 'Disable tree shaking of icons when building the app.',
      negatable: false,
    );
  }

  void usesFlavorOption() {
    argParser.addOption('flavor', help: 'Flavor of the app to run.');
  }

  void usesAppNameOption() {
    argParser.addOption(
      'app-name',
      help: 'Display name of the app under test.',
      valueHelp: 'Awesome App',
    );
  }

  void usesLabelOption() {
    argParser.addFlag(
      'label',
      help: 'Display the label over the application under test.',
      defaultsTo: true,
    );
  }

  void usesDartDefineOption() {
    argParser.addMultiOption(
      'dart-define',
      aliases: ['dart-defines'],
      help:
          'Additional key-value pairs that will be available to the app '
          'under test.',
      valueHelp: 'KEY=VALUE',
    );
  }

  void usesPortOptions() {
    argParser
      ..addOption(
        'test-server-port',
        help: 'Port to use for server running in the test instrumentation app.',
        defaultsTo: _defaultTestServerPort.toString(),
      )
      ..addOption(
        'app-server-port',
        help: 'Port to use for server running in the app under test.',
        defaultsTo: _defaultAppServerPort.toString(),
      );
  }

  void usesDartDefineFromFileOption() {
    argParser.addMultiOption(
      'dart-define-from-file',
      help:
          'Environment configuration from a provided path that will be available'
          'to the app under test.',
      valueHelp: 'config/test.json',
    );
  }

  void usesTagsOption() {
    argParser.addOption(
      'tags',
      help: 'Tags to filter the tests by.',
      valueHelp: '(chrome || firefox) && !slow',
    );
  }

  void usesExcludeTagsOption() {
    argParser.addOption(
      'exclude-tags',
      help: 'Tags to exclude the tests by.',
      valueHelp: 'safari',
    );
  }

  void usesAndroidOptions() {
    argParser.addOption(
      'package-name',
      help: 'Package name of the Android app under test.',
      valueHelp: 'pl.leancode.awesomeapp',
    );
  }

  void usesIOSOptions() {
    argParser
      ..addOption(
        'bundle-id',
        help: 'Bundle identifier of the iOS app under test.',
        valueHelp: 'pl.leancode.AwesomeApp',
      )
      ..addFlag(
        'clear-permissions',
        help:
            'Clear permissions available through XCUIProtectedResource API before running each test.',
        negatable: false,
      )
      ..addFlag(
        'full-isolation',
        help:
            '(Experimental) Uninstall the app between test runs on iOS Simulator to achieve full isolation.',
        negatable: false,
      )
      ..addOption(
        'ios',
        help:
            'Pass iOS version. If empty, `latest` will be used. This flag only works with iOS simulator.',
        valueHelp: '17.5',
      );
  }

  /// Registers the experimental `--emit-test-manifest` flag, shared by the iOS
  /// and Android build/test paths.
  ///
  /// Declared with a null default (via [optionalBoolArg]) so that "flag not
  /// passed" is distinguishable from an explicit `--no-emit-test-manifest`;
  /// this lets the CLI flag override the persistent `patrol.emit_test_manifest`
  /// pubspec setting when present, and fall back to it otherwise.
  void usesEmitTestManifestOption() {
    argParser.addFlag(
      'emit-test-manifest',
      help:
          'Experimental: discover Dart tests at build time (host `flutter '
          'test`) and generate static native test methods, so each Dart test '
          'becomes an individually-selectable native test and the runtime '
          'discovery launch is skipped. Defaults to the '
          '`patrol.emit_test_manifest` value in pubspec.yaml.',
      defaultsTo: null,
    );
  }

  /// Registers `--only`, which selects already-built tests by their Dart name or
  /// by test file. Selection happens natively (the entry is mapped to the
  /// generated test method or class through the build-time manifest), so it needs
  /// no rebuild.
  void usesOnlyOption() {
    argParser.addMultiOption(
      'only',
      help:
          'Run only the given test(s): either the exact Dart name (as printed '
          'during discovery) or the path of a test file, which runs that whole '
          'file. Repeatable; omit to run every built test.',
      valueHelp: 'example_test logs in',
    );
  }

  void usesMacOSOptions() {
    argParser.addOption(
      'bundle-id',
      help: 'Bundle identifier of the MacOS app under test.',
      valueHelp: 'pl.leancode.macos.AwesomeApp',
    );
  }

  // Runtime-only options

  void usesUninstallOption() {
    argParser.addFlag(
      'uninstall',
      help: 'Uninstall the app before and after the test finishes.',
      defaultsTo: true,
    );
  }

  void usesShowFlutterLogs() {
    argParser.addFlag(
      'show-flutter-logs',
      help: 'Show Flutter logs while running the tests.',
    );
  }

  void usesHideTestSteps() {
    argParser.addFlag(
      'hide-test-steps',
      help:
          'Hide test steps while running the tests. Will be ignored if web sharding is enabled.',
    );
  }

  void usesClearTestSteps() {
    argParser.addFlag(
      'clear-test-steps',
      help: 'Clear test steps after the test finishes.',
      defaultsTo: true,
    );
  }

  void usesCheckCompatibilityOption() {
    argParser.addFlag(
      'check-compatibility',
      defaultsTo: true,
      help: 'Verify if the dependencies are compatible between each other.',
    );
  }

  void usesBuildNameOption() {
    argParser.addOption(
      'build-name',
      help: 'Version name of the app.',
      valueHelp: '1.2.3',
    );
  }

  void usesBuildNumberOption() {
    argParser.addOption(
      'build-number',
      help: 'Version code of the app.',
      valueHelp: '123',
    );
  }

  void usesWeb() {
    argParser
      ..addOption(
        'web-results-dir',
        help: 'Directory where test results will be saved.',
        valueHelp: 'test-results',
      )
      ..addOption(
        'web-report-dir',
        help: 'Directory where test reports will be saved.',
        valueHelp: 'playwright-report',
      )
      ..addOption(
        'web-retries',
        help: 'Number of times to retry failed tests.',
        valueHelp: 'number',
      )
      ..addOption(
        'web-video',
        help: 'Video recording mode.',
        allowed: ['off', 'on', 'retain-on-failure', 'on-first-retry'],
      )
      ..addOption(
        'web-timeout',
        help: 'Maximum time in milliseconds for single test execution.',
        valueHelp: 'number',
      )
      ..addOption(
        'web-workers',
        help: 'Maximum number of parallel worker processes for test execution.',
        valueHelp: 'number',
      )
      ..addOption(
        'web-reporter',
        help: 'Test reporters to use. JSON array of reporter names.',
        valueHelp: '\'["html", "json", "list"]\'',
      )
      ..addOption(
        'web-locale',
        help: 'Locale for browser emulation.',
        valueHelp: 'en-US | pl-PL',
      )
      ..addOption(
        'web-timezone',
        help: 'Timezone for browser emulation.',
        valueHelp: 'Europe/Paris',
      )
      ..addOption(
        'web-color-scheme',
        help: 'Preferred color scheme for browser emulation.',
        allowed: ['light', 'dark', 'no-preference'],
      )
      ..addOption(
        'web-geolocation',
        help:
            'Geolocation for browser context. JSON object with latitude and longitude.',
        valueHelp: '\'{"latitude": 51.5074, "longitude": -0.1278}\'',
      )
      ..addOption(
        'web-permissions',
        help:
            'Permissions to grant to the browser context. JSON array of permission names.',
        valueHelp: '\'["geolocation", ...]\'',
      )
      ..addOption(
        'web-user-agent',
        help: 'Custom user agent string for browser context.',
        valueHelp: 'user agent string',
      )
      ..addOption(
        'web-viewport',
        help:
            'Viewport size for browser context. JSON object with width and height.',
        valueHelp: '\'{"width": 1920, "height": 1080}\'',
      )
      ..addOption(
        'web-global-timeout',
        help: 'Maximum total time in milliseconds for the entire test run.',
        valueHelp: 'number',
      )
      ..addOption(
        'web-shard',
        help:
            'Shard tests and execute only the selected shard. '
            'Specify in the format "current/total" (e.g., "1/4" for the first of 4 shards).',
        valueHelp: '1/4',
      )
      ..addFlag(
        'web-headless',
        help: 'Whether to run browser in headless mode.',
        defaultsTo: null,
      )
      ..addOption(
        'web-port',
        help: 'Port to use for the web server.',
        valueHelp: '8080',
      )
      ..addOption(
        'web-server-timeout',
        help:
            'Maximum time in seconds to wait for the Flutter web server to start. '
            'Defaults to 120 (2 minutes).',
        valueHelp: 'number',
      )
      ..addOption(
        'web-browser-args',
        help: 'Custom browser launch arguments. JSON array of strings.',
        valueHelp: '\'["--no-sandbox", "--disable-gpu"]\'',
      )
      ..addOption(
        'web-channel',
        help:
            'Browser distribution channel, e.g. a branded build instead of '
            'the bundled Chromium, see https://playwright.dev/docs/browsers.',
        valueHelp: 'chromium|chrome|msedge|...',
      )
      ..addOption(
        'web-executable-path',
        help:
            'Path to a custom Chromium-based browser binary to use instead of '
            'the bundled one. Takes precedence over --web-channel.',
        valueHelp: 'path',
      )
      ..addOption(
        'web-slow-mo',
        help:
            'Slow down operations by the specified number of milliseconds. Useful for debugging.',
        valueHelp: 'number',
      )
      ..addFlag(
        'web-chromium-sandbox',
        help: 'Whether to enable the Chromium sandbox.',
        defaultsTo: null,
      )
      ..addOption(
        'web-downloads-path',
        help: 'Directory where downloaded files will be saved.',
        valueHelp: 'path',
      )
      ..addOption(
        'web-ignore-default-args',
        help:
            "Skip Playwright's default browser arguments. Pass true/false or "
            'a JSON array of arguments to skip.',
        valueHelp: 'true | false | \'["--mute-audio"]\'',
      )
      ..addOption(
        'web-proxy',
        help: 'Network proxy configuration. JSON object.',
        valueHelp: '\'{"server": "http://myproxy:3128"}\'',
      )
      ..addOption(
        'web-browser-timeout',
        help:
            'Maximum time in milliseconds to wait for the browser instance to start.',
        valueHelp: 'number',
      )
      ..addOption(
        'web-traces-dir',
        help: 'Directory where trace files will be saved.',
        valueHelp: 'path',
      )
      ..addFlag(
        'web-bypass-csp',
        help: 'Whether to bypass the page Content-Security-Policy.',
        defaultsTo: null,
      )
      ..addFlag(
        'web-ignore-https-errors',
        help: 'Whether to ignore HTTPS errors when sending network requests.',
        defaultsTo: null,
      )
      ..addFlag(
        'web-offline',
        help: 'Whether to emulate network being offline.',
        defaultsTo: null,
      )
      ..addOption(
        'web-http-credentials',
        help: 'Credentials for HTTP authentication. JSON object.',
        valueHelp: '\'{"username": "user", "password": "pass"}\'',
      )
      ..addOption(
        'web-extra-http-headers',
        help: 'Additional HTTP headers sent with every request. JSON object.',
        valueHelp: '\'{"X-My-Header": "value"}\'',
      )
      ..addOption(
        'web-screenshot',
        help: 'Screenshot capture mode.',
        allowed: ['off', 'on', 'only-on-failure', 'on-first-failure'],
      )
      ..addOption(
        'web-trace',
        help: 'Trace recording mode.',
        allowed: [
          'off',
          'on',
          'retain-on-failure',
          'on-first-retry',
          'on-all-retries',
          'retain-on-first-failure',
        ],
      )
      ..addOption(
        'web-storage-state',
        help:
            'Path to a file with the storage state to seed the browser context with.',
        valueHelp: 'path',
      )
      ..addFlag(
        'web-accept-downloads',
        help: 'Whether to automatically accept all downloads.',
        defaultsTo: null,
      );
  }

  void usesVideoRecordingOptions() {
    argParser
      ..addFlag(
        'record-video',
        help:
            'Record a video of each test case. Android: emulators, and '
            'physical devices depending on the vendor. iOS: simulators and '
            'physical devices; `patrol test` takes the recordings from the '
            '`.xcresult` after the run (Xcode 16 and iOS 17 or newer; otherwise '
            'simulators only), `patrol develop` records simulators only.',
      )
      ..addOption(
        'video-output-dir',
        help:
            'Directory to save recorded videos. Defaults to '
            '<test-directory>/videos.',
        valueHelp: 'path/to/videos',
      )
      ..addOption(
        'video-size',
        help: 'Video recording size (e.g., 1280x720). Android only.',
        valueHelp: '1280x720',
      )
      ..addOption(
        'video-bit-rate',
        help: 'Video recording bit rate in bits per second. Android only.',
        valueHelp: '4000000',
      )
      ..addOption(
        'screenshots-output-dir',
        help:
            'Directory to save native screenshots collected after a `patrol '
            'test` run: pulled from the device on Android, and exported from '
            'the `.xcresult` bundle on iOS (requires Xcode 16 or newer). '
            'Defaults to <test-directory>/screenshots.',
        valueHelp: 'path/to/screenshots',
      );
  }

  void usesReportOptions() {
    argParser
      ..addFlag(
        'html-report',
        help:
            'Generate a self-contained HTML report of the run, with each '
            "test's steps, exception and duration, plus the videos recorded "
            'with --record-video.',
      )
      ..addOption(
        'html-report-path',
        help:
            'Where to write the HTML report. Defaults to '
            '<test directory>/reports/patrol_report.html. Implies '
            '--html-report.',
        valueHelp: 'path/to/report.html',
      )
      ..addFlag(
        'junit-report',
        help:
            'Generate a JUnit XML report of the run, for CI systems that '
            'display test results.',
      )
      ..addOption(
        'junit-report-path',
        help:
            'Where to write the JUnit report. Defaults to '
            '<test directory>/reports/patrol_junit.xml. Implies '
            '--junit-report.',
        valueHelp: 'path/to/junit.xml',
      );
  }

  /// Which reports this run should write, from the options added by
  /// [usesReportOptions]. Passing a path is enough to ask for a report.
  ReportConfig parseReportConfig({
    required String testDirectory,
    required String testFileSuffix,
  }) {
    String? outputPath(String flag, String defaultPath) =>
        stringArg('$flag-path') ?? (boolArg(flag) ? defaultPath : null);

    return ReportConfig(
      htmlPath: outputPath(
        'html-report',
        ReportConfig.defaultHtmlPath(testDirectory),
      ),
      junitPath: outputPath(
        'junit-report',
        ReportConfig.defaultJUnitPath(testDirectory),
      ),
      testDirectory: testDirectory,
      testFileSuffix: testFileSuffix,
    );
  }

  /// Gets the parsed command-line flag named [name] as a `bool`.
  ///
  /// If no flag named [name] was added to the `ArgParser`, an [ArgumentError]
  /// will be thrown.
  bool boolArg(String name) => argResults![name] as bool;

  /// Gets the parsed command-line flag named [name] as a nullable `bool`.
  ///
  /// Returns null if the flag was declared with a null default and wasn't
  /// passed on the command line.
  bool? optionalBoolArg(String name) => argResults![name] as bool?;

  /// Gets the parsed command-line option named [name] as a `String`.
  ///
  /// If no option named [name] was added to the `ArgParser`, an [ArgumentError]
  /// will be thrown.
  String? stringArg(String name) => argResults![name] as String?;

  /// Gets the parsed command-line option named [name] as an `int`.
  int? intArg(String name) {
    final value = stringArg(name);
    if (value == null) {
      return null;
    }

    return int.tryParse(value);
  }

  /// Gets the parsed command-line option named [name] as `List<String>`.
  List<String> stringsArg(String name) {
    return argResults![name]! as List<String>? ?? <String>[];
  }

  FlutterCommand get flutterCommand {
    final arg = globalResults?['flutter-command'] as String?;

    var cmd = arg;
    if (cmd == null || cmd.isEmpty) {
      cmd = Platform.environment['PATROL_FLUTTER_COMMAND'];
    }

    if (cmd == null || cmd.isEmpty) {
      cmd = 'flutter';
    }

    return FlutterCommand.parse(cmd);
  }

  BuildMode get buildMode {
    if (!_usesBuildOption) {
      // If this happens, it's a developer fault, not the user's.
      throw StateError('This command does not support build mode option');
    }

    final buildModes = {
      if (boolArg('debug')) BuildMode.debug,
      if (boolArg('profile')) BuildMode.profile,
      if (boolArg('release')) BuildMode.release,
    };
    if (buildModes.isEmpty) {
      buildModes.add(BuildMode.debug);
    }

    if (buildModes.length > 1) {
      throwToolExit('Only one build mode can be specified');
    }

    return buildModes.single;
  }

  int get appServerPort {
    final port = intArg('app-server-port');
    if (port == null) {
      throw StateError('Command tried to use appServerPort but it is null');
    }
    return port;
  }

  int get testServerPort {
    final port = intArg('test-server-port');
    if (port == null) {
      throw StateError('Command tried to use testServerPort but it is null');
    }
    return port;
  }

  /// The name of the command in the online docs (https://patrol.leancode.co),
  /// if different than [name].
  String? get docsName => name;

  @override
  String? get usageFooter {
    return 'Read detailed docs at https://patrol.leancode.co/cli-commands/$docsName';
  }
}
