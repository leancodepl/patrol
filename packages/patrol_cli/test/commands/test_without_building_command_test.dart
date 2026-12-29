import 'package:args/command_runner.dart';
import 'package:file/memory.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/commands/test_without_building.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/crossplatform/video_recording_config.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/pubspec_reader.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:patrol_cli/src/runner/patrol_command.dart';
import 'package:patrol_cli/src/test_bundler.dart';
import 'package:test/test.dart';

import '../src/mocks.dart';

class _FakeAndroidAppOptions extends Fake implements AndroidAppOptions {}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeAndroidAppOptions());
    registerFallbackValue(const FlutterCommand('flutter'));
  });

  Future<VideoRecordingConfig?> runOnAndroid(
    List<String> args, {
    bool realDevice = false,
  }) async {
    final device = Device(
      name: 'Android',
      id: 'test-device',
      targetPlatform: TargetPlatform.android,
      real: realDevice,
    );
    final finder = MockDeviceFinder();
    when(
      () => finder.find(any(), flutterCommand: any(named: 'flutterCommand')),
    ).thenAnswer((_) async => [device]);

    final backend = MockAndroidTestBackend();
    late VideoRecordingConfig? receivedConfig;
    when(
      () => backend.executeWithoutBuilding(
        any(),
        device,
        showFlutterLogs: any(named: 'showFlutterLogs'),
        hideTestSteps: any(named: 'hideTestSteps'),
        clearTestSteps: any(named: 'clearTestSteps'),
        onlyTests: any(named: 'onlyTests'),
        videoConfig: any(named: 'videoConfig'),
      ),
    ).thenAnswer((call) async {
      receivedConfig =
          call.namedArguments[#videoConfig] as VideoRecordingConfig?;
    });

    final root = MemoryFileSystem.test().currentDirectory;
    root
        .childFile('pubspec.yaml')
        .writeAsStringSync('name: example\npatrol:\n  test_directory: e2e\n');
    final logger = MockLogger();
    final runner = CommandRunner<int>('patrol', 'Patrol');
    addGlobalFlags(runner.argParser);
    runner.addCommand(
      TestWithoutBuildingCommand(
        deviceFinder: finder,
        testBundler: TestBundler(projectRoot: root, logger: logger),
        pubspecReader: PubspecReader(projectRoot: root),
        androidTestBackend: backend,
        iosTestBackend: MockIOSTestBackend(),
        analytics: MockAnalytics(),
        logger: logger,
      ),
    );
    expect(await runner.run(['test-without-building', ...args]), 0);
    return receivedConfig;
  }

  test('forwards explicit emulator recording options to the backend', () async {
    final config = (await runOnAndroid([
      '--record-video',
      '--video-output-dir=build/videos',
      '--video-size=1280x720',
      '--video-bit-rate=4000000',
    ]))!;
    expect(config.enabled, isTrue);
    expect(config.outputDirectory, 'build/videos');
    expect(config.size, '1280x720');
    expect(config.bitRate, 4000000);
  });

  test(
    'defaults to the videos folder in the configured test directory',
    () async {
      final config = (await runOnAndroid(['--record-video']))!;
      expect(config.outputDirectory, 'e2e/videos');
      expect(config.size, isNull);
      expect(config.bitRate, isNull);
    },
  );

  test('omits recording config when recording is off', () async {
    expect(await runOnAndroid(['--video-output-dir=build/videos']), isNull);
  });

  test('omits recording config on a physical Android device', () async {
    expect(await runOnAndroid(['--record-video'], realDevice: true), isNull);
  });
}
