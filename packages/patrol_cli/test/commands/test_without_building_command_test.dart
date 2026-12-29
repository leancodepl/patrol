import 'package:args/command_runner.dart';
import 'package:file/memory.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/commands/test_without_building.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/pubspec_reader.dart';
import 'package:patrol_cli/src/report/report_config.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:patrol_cli/src/test_bundler.dart';
import 'package:test/test.dart';

import '../src/mocks.dart';

const _device = Device(
  name: 'Pixel 9',
  id: 'emulator-5554',
  targetPlatform: TargetPlatform.android,
  real: false,
);

void main() {
  setUpAll(() {
    registerFallbackValue(_device);
    registerFallbackValue(const FlutterCommand('flutter'));
    registerFallbackValue(
      const AndroidAppOptions(
        flutter: FlutterAppOptions(
          command: FlutterCommand('flutter'),
          target: 'patrol_test/test_bundle.dart',
          flavor: null,
          buildMode: BuildMode.debug,
          dartDefines: {},
          dartDefineFromFilePaths: [],
          buildName: null,
          buildNumber: null,
        ),
        appServerPort: 8080,
        testServerPort: 8081,
        uninstall: false,
      ),
    );
  });

  group('TestWithoutBuildingCommand', () {
    late MemoryFileSystem fs;

    setUp(() {
      fs = MemoryFileSystem.test();
      fs.directory('/project').createSync();
    });

    /// Runs the command and returns the report config the backend got.
    Future<ReportConfig> reportConfigOf(List<String> args) async {
      final logger = MockLogger();
      final deviceFinder = MockDeviceFinder();
      final pubspecReader = MockPubspecReader();
      final androidTestBackend = MockAndroidTestBackend();
      final rootDirectory = fs.directory('/project');
      when(
        () => deviceFinder.find(
          any(),
          flutterCommand: any(named: 'flutterCommand'),
        ),
      ).thenAnswer((_) async => [_device]);
      when(
        pubspecReader.read,
      ).thenReturn(PatrolPubspecConfig.empty(flutterPackageName: 'app'));

      ReportConfig? reportConfig;
      when(
        () => androidTestBackend.executeWithoutBuilding(
          any(),
          any(),
          flavor: any(named: 'flavor'),
          showFlutterLogs: any(named: 'showFlutterLogs'),
          hideTestSteps: any(named: 'hideTestSteps'),
          clearTestSteps: any(named: 'clearTestSteps'),
          onlyTests: any(named: 'onlyTests'),
          reportConfig: any(named: 'reportConfig'),
        ),
      ).thenAnswer((invocation) async {
        reportConfig =
            invocation.namedArguments[#reportConfig] as ReportConfig?;
      });

      final runner = CommandRunner<int>('patrol', 'Test runner')
        ..argParser.addOption('flutter-command', defaultsTo: 'flutter')
        ..addCommand(
          TestWithoutBuildingCommand(
            deviceFinder: deviceFinder,
            testBundler: TestBundler(
              projectRoot: rootDirectory,
              logger: logger,
            ),
            pubspecReader: pubspecReader,
            androidTestBackend: androidTestBackend,
            iosTestBackend: MockIOSTestBackend(),
            rootDirectory: rootDirectory,
            analytics: MockAnalytics(),
            logger: logger,
          ),
        );
      expect(await runner.run(['test-without-building', ...args]), 0);
      return reportConfig!;
    }

    test('gives the report the paths of all test files', () async {
      fs
          .file('/project/patrol_test/my-feature/login_test.dart')
          .createSync(recursive: true);

      final config = await reportConfigOf(['--junit-report']);

      expect(config.testFilePaths, {
        'my_feature.login_test': 'patrol_test/my-feature/login_test.dart',
      });
    });

    test('reports without the sources of the tests', () async {
      final config = await reportConfigOf(['--junit-report']);

      expect(config.enabled, isTrue);
      expect(config.testFilePaths, isEmpty);
    });
  });
}
