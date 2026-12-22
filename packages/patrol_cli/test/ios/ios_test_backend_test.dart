import 'dart:async';
import 'dart:convert';
import 'dart:io' show ProcessException, ProcessResult, ProcessSignal;

import 'package:dispose_scope/dispose_scope.dart';
import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:meta/meta.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/crossplatform/video_recording_config.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:platform/testing.dart';
import 'package:process/process.dart';
import 'package:test/test.dart';

import '../src/fakes.dart' show FakeProcess;
import '../src/mocks.dart';

const legacyRunnerLine = 'PATROL_INTEGRATION_TEST_IOS_RUNNER(RunnerUITests)';

/// PNG file signature followed by a couple of filler bytes.
final _pngBytes = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0];

/// Binary plist signature - what XCTest's automatic "UI Snapshot" element-tree
/// attachments look like (not an image).
final _bplistBytes = <int>[0x62, 0x70, 0x6C, 0x69, 0x73, 0x74, 0x30, 0x30];

/// First bytes of an ISO media (.mp4/.mov) file: box size, then `ftyp`.
final _mp4Bytes = <int>[0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x71, 0x74];

/// The 60-byte "pending attachment" text stub XCTest leaves for a killed run.
final _stubBytes = utf8.encode(
  'Unexpected Error: Finished test run with pending attachment.',
);

void main() {
  group('BuildMode', () {
    test('infers build options in debug mode when flavor is null', () {
      const buildMode = BuildMode.debug;
      String? flavor;

      expect(buildMode.createConfiguration(flavor), 'Debug');
      expect(buildMode.createScheme(flavor), 'Runner');
    });

    test('infers build options in debug mode when flavor is not null', () {
      const buildMode = BuildMode.debug;
      const flavor = 'dev';

      expect(buildMode.createConfiguration(flavor), 'Debug-dev');
      expect(buildMode.createScheme(flavor), 'dev');
    });

    test('infers build options in release mode when flavor is null', () {
      const buildMode = BuildMode.release;
      String? flavor;

      expect(buildMode.createConfiguration(flavor), 'Release');
      expect(buildMode.createScheme(flavor), 'Runner');
    });

    test('infers build options in release mode when flavor is not null', () {
      const buildMode = BuildMode.release;
      const flavor = 'prod';

      expect(buildMode.createConfiguration(flavor), 'Release-prod');
      expect(buildMode.createScheme(flavor), 'prod');
    });
  });

  group('IOSTestBackend', () {
    late IOSTestBackend iosTestBackend;
    late FileSystem fs;

    setUp(() {
      fs = MemoryFileSystem.test();
      fs.directory('example_app').createSync();
      fs.currentDirectory = 'example_app';

      iosTestBackend = IOSTestBackend(
        processManager: FakeProcessManager(),
        platform: TestNativePlatform(),
        fs: fs,
        rootDirectory: fs.currentDirectory,
        parentDisposeScope: DisposeScope(),
        logger: FakeLogger(),
      );
    });

    group('xcTestRunPath', () {
      @isTest
      void testXcTestRunPath(
        String description, {
        String scheme = 'Runner',
        bool simulator = false,
        String? arch,
        String? testPlan,
      }) {
        test(description, () async {
          final target = simulator ? 'iphonesimulator' : 'iphoneos';
          final archSuffix = arch != null ? '-$arch' : '';

          final xcTestPlan = testPlan != null ? '-$testPlan' : '';

          final name =
              '${scheme}_$xcTestPlan${target}16.2$archSuffix.xctestrun';

          fs
              .file('build/ios_integ/Build/Products/$name')
              .createSync(recursive: true);

          final found = await iosTestBackend.xcTestRunPath(
            real: !simulator,
            scheme: scheme,
            sdkVersion: '16.2',
          );

          expect(found, '/example_app/build/ios_integ/Build/Products/$name');
        });
      }

      testXcTestRunPath('finds xctestrun with no arch on iphoneos');

      testXcTestRunPath(
        'finds xctestrun with single arch on iphoneos',
        arch: 'arm64',
      );

      testXcTestRunPath(
        'finds xctestrun with single arch on iphoneos (test plan)',
        arch: 'arm64',
        testPlan: 'TestPlan',
      );

      testXcTestRunPath(
        'finds xctestrun with double arch on iphoneos',
        arch: 'arm64-x86_64',
      );

      testXcTestRunPath(
        'finds xctestrun with no arch and custom scheme on iphoneos',
        scheme: 'dev',
      );

      testXcTestRunPath(
        'finds xctestrun with single arch and custom scheme on iphoneos',
        arch: 'arm64',
        scheme: 'dev',
      );

      testXcTestRunPath(
        'finds xctestrun with double arch and custom scheme on iphoneos',
        arch: 'arm64-x86_64',
        scheme: 'dev',
      );

      testXcTestRunPath(
        'finds xctestrun with no arch on iphonesimulator',
        simulator: true,
      );

      testXcTestRunPath(
        'finds xctestrun with single arch on iphonesimulator',
        arch: 'arm64',
        simulator: true,
      );

      testXcTestRunPath(
        'finds xctestrun with double arch on iphonesimulator',
        arch: 'arm64-x86_64',
        simulator: true,
      );

      testXcTestRunPath(
        'finds xctestrun with no arch and custom scheme on iphonesimulator',
        simulator: true,
        scheme: 'dev',
      );

      testXcTestRunPath(
        'finds xctestrun with single arch and custom scheme on iphonesimulator',
        arch: 'arm64',
        simulator: true,
        scheme: 'dev',
      );

      testXcTestRunPath(
        'finds xctestrun with double arch and custom scheme on iphonesimulator',
        arch: 'arm64-x86_64',
        simulator: true,
        scheme: 'dev',
      );

      testXcTestRunPath(
        'finds xctestrun with double arch and custom scheme on iphonesimulator (test plan)',
        arch: 'arm64-x86_64',
        simulator: true,
        scheme: 'dev',
        testPlan: 'SomeTestPlan',
      );

      test(
        'finds xctestrun with absolutePath when cwd is the ios directory',
        () async {
          const name = 'Runner_iphoneos16.2.xctestrun';
          fs
              .file('build/ios_integ/Build/Products/$name')
              .createSync(recursive: true);
          fs.directory('ios').createSync();
          fs.currentDirectory = 'ios';

          final found = await iosTestBackend.xcTestRunPath(
            real: true,
            scheme: 'Runner',
            sdkVersion: '16.2',
          );

          expect(found, '/example_app/build/ios_integ/Build/Products/$name');
        },
      );

      test('returns a CWD-relative path when absolutePath is false', () async {
        const name = 'Runner_iphoneos16.2.xctestrun';
        fs
            .file('build/ios_integ/Build/Products/$name')
            .createSync(recursive: true);

        final found = await iosTestBackend.xcTestRunPath(
          real: true,
          scheme: 'Runner',
          sdkVersion: '16.2',
          absolutePath: false,
        );

        expect(found, 'build/ios_integ/Build/Products/$name');
      });
    });

    group('extractVmServiceUrl', () {
      // As printed by `xcrun simctl spawn <udid> log stream --type log`.
      test('extracts the URL from the simulator log line', () {
        const line =
            '2026-09-04 13:17:11.693981+0200 0x1cb243   Default     0x0      '
            '            39258  0    Runner: (Flutter) flutter: The Dart VM '
            'service is listening on http://127.0.0.1:54296/4crAtS2Ux7w=/';

        expect(
          IOSTestBackend.extractVmServiceUrl(line),
          'http://127.0.0.1:54296/4crAtS2Ux7w=/',
        );
      });

      test('ignores other log lines', () {
        expect(
          IOSTestBackend.extractVmServiceUrl(
            'Runner: (Flutter) flutter: PATROL_LOG {"type":"step"}',
          ),
          isNull,
        );
      });
    });

    group('stripFlavorFromAppId', () {
      test('simply returns appId when flavor is null', () {
        const appId = 'com.company.app';
        const String? flavor = null;

        expect(
          iosTestBackend.stripFlavorFromAppId(appId, flavor),
          'com.company.app',
        );
      });

      test('works when appId contains flavor', () {
        const appId = 'com.company.app.dev';
        const flavor = 'dev';

        expect(
          iosTestBackend.stripFlavorFromAppId(appId, flavor),
          'com.company.app',
        );
      });

      test('ignores when appId contains flavor not preceded by a dot', () {
        const appId = 'com.company.app_dev';
        const flavor = 'dev';

        expect(
          iosTestBackend.stripFlavorFromAppId(appId, flavor),
          'com.company.app_dev',
        );
      });
    });

    group('build', () {
      void writeRunner({required bool static}) {
        final body = static
            ? 'PATROL_INTEGRATION_TEST_IOS_RUNNER_STATIC_BASE(RunnerUITests)\n'
                  '#include "PatrolGeneratedTests.inc"\n'
            : 'PATROL_INTEGRATION_TEST_IOS_RUNNER(RunnerUITests)\n';
        fs.file('ios/RunnerUITests/RunnerUITests.m')
          ..createSync(recursive: true)
          ..writeAsStringSync(body);
      }

      IOSAppOptions options({required bool emitTestManifest}) => IOSAppOptions(
        flutter: const FlutterAppOptions(
          command: FlutterCommand('flutter'),
          target: 'patrol_test/test_bundle.dart',
          flavor: null,
          buildMode: BuildMode.release,
          dartDefines: {},
          dartDefineFromFilePaths: [],
          buildName: null,
          buildNumber: null,
        ),
        bundleId: 'com.company.app',
        scheme: 'Runner',
        configuration: 'Release',
        simulator: false,
        osVersion: 'latest',
        appServerPort: 8080,
        testServerPort: 8081,
        emitTestManifest: emitTestManifest,
      );

      const legacyRunner =
          'PATROL_INTEGRATION_TEST_IOS_RUNNER(RunnerUITests)\n';
      const currentRunner =
          'PATROL_INTEGRATION_TEST_IOS_RUNNER(RunnerUITests)\n'
          '#if __has_include("PatrolGeneratedTests.inc")\n'
          '#include "PatrolGeneratedTests.inc"\n'
          '#endif\n';

      File runner() => fs.file('ios/RunnerUITests/RunnerUITests.m');
      File inc() => fs.file('ios/RunnerUITests/PatrolGeneratedTests.inc');

      // The fake process manager throws once the build gets past the setup
      // checks, so a non-ToolExit error means the checks passed.
      Future<void> buildPastSetup({required bool emitTestManifest}) =>
          expectLater(
            iosTestBackend.build(options(emitTestManifest: emitTestManifest)),
            throwsA(isNot(isA<ToolExit>())),
          );

      test(
        'builds with discovery when the runner includes the tests',
        () async {
          runner()
            ..createSync(recursive: true)
            ..writeAsStringSync(currentRunner);

          await buildPastSetup(emitTestManifest: true);

          expect(runner().readAsStringSync(), currentRunner);
        },
      );

      test('stops when discovery is on and the include is missing', () async {
        writeRunner(static: false);

        await expectLater(
          iosTestBackend.build(options(emitTestManifest: true)),
          throwsA(
            isA<ToolExit>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('#include "PatrolGeneratedTests.inc"'),
                contains('--no-emit-test-manifest'),
              ),
            ),
          ),
        );
        expect(runner().readAsStringSync(), legacyRunner);
      });

      test('leaves a pre-5.0 runner alone when discovery is off', () async {
        writeRunner(static: false);

        await buildPastSetup(emitTestManifest: false);

        expect(runner().readAsStringSync(), legacyRunner);
        expect(inc().existsSync(), isFalse);
      });

      test(
        'deletes a stale .inc when the runner does not include it',
        () async {
          writeRunner(static: false);
          inc()
            ..createSync(recursive: true)
            ..writeAsStringSync(
              '@interface PatrolGeneratedTests_old : X\n@end\n',
            );

          await buildPastSetup(emitTestManifest: false);

          expect(inc().existsSync(), isFalse);
        },
      );

      test('empties a stale .inc when the runner includes it', () async {
        writeRunner(static: true);
        inc()
          ..createSync(recursive: true)
          ..writeAsStringSync(
            '@interface PatrolGeneratedTests_old : X\n@end\n',
          );

        await buildPastSetup(emitTestManifest: false);

        expect(inc().readAsStringSync(), isNot(contains('@interface')));
      });

      test('keeps an unchanged empty .inc untouched', () async {
        writeRunner(static: true);
        await buildPastSetup(emitTestManifest: false);
        final modified = DateTime(2020);
        inc().setLastModifiedSync(modified);

        await buildPastSetup(emitTestManifest: false);

        expect(inc().lastModifiedSync(), modified);
      });

      for (final emitTestManifest in [true, false]) {
        test(
          'accepts a 4.x STATIC_BASE runner (discovery: $emitTestManifest)',
          () async {
            writeRunner(static: true);
            final before = runner().readAsStringSync();

            await buildPastSetup(emitTestManifest: emitTestManifest);

            expect(runner().readAsStringSync(), before);
          },
        );
      }
    });

    group('discoverySetupProblem', () {
      File runner() =>
          fs.file('ios/RunnerUITests/RunnerUITests.m')
            ..createSync(recursive: true);

      test('is null when the runner includes the generated tests', () {
        runner().writeAsStringSync(
          '$legacyRunnerLine\n#include "PatrolGeneratedTests.inc"\n',
        );

        expect(iosTestBackend.discoverySetupProblem(), isNull);
      });

      test('is null without a runner', () {
        expect(iosTestBackend.discoverySetupProblem(), isNull);
      });

      test('names the lines to add when the include is missing', () {
        runner().writeAsStringSync('$legacyRunnerLine;\r\n');

        expect(
          iosTestBackend.discoverySetupProblem(),
          contains('#if __has_include("PatrolGeneratedTests.inc")'),
        );
        expect(runner().readAsStringSync(), '$legacyRunnerLine;\r\n');
      });
    });

    group('hasGeneratedTests', () {
      File modeFile() =>
          fs.file('build/ios_integ/patrol_test_discovery_mode')
            ..createSync(recursive: true);
      File inc() =>
          fs.file('ios/RunnerUITests/PatrolGeneratedTests.inc')
            ..createSync(recursive: true);

      test('reads the mode stored with the build', () {
        modeFile().writeAsStringSync('build-time');

        expect(iosTestBackend.hasGeneratedTests, isTrue);
      });

      test('ignores a leftover .inc when the build used runtime discovery', () {
        modeFile().writeAsStringSync('runtime');
        inc().writeAsStringSync(
          '@interface PatrolGeneratedTests_a : X\n@end\n',
        );

        expect(iosTestBackend.hasGeneratedTests, isFalse);
      });

      test('falls back to the .inc for a build without a stored mode', () {
        inc().writeAsStringSync(
          '@interface PatrolGeneratedTests_a : X\n@end\n',
        );

        expect(iosTestBackend.hasGeneratedTests, isTrue);
      });

      test('a new build drops the mode of the previous one', () async {
        modeFile().writeAsStringSync('build-time');
        fs.file('ios/RunnerUITests/RunnerUITests.m')
          ..createSync(recursive: true)
          ..writeAsStringSync(legacyRunnerLine);

        await expectLater(
          iosTestBackend.build(
            IOSAppOptions(
              flutter: const FlutterAppOptions(
                command: FlutterCommand('flutter'),
                target: 'patrol_test/test_bundle.dart',
                flavor: null,
                buildMode: BuildMode.release,
                dartDefines: {},
                dartDefineFromFilePaths: [],
                buildName: null,
                buildNumber: null,
              ),
              scheme: 'Runner',
              configuration: 'Release',
              simulator: false,
              osVersion: 'latest',
              appServerPort: 8080,
              testServerPort: 8081,
            ),
          ),
          throwsA(isNot(isA<ToolExit>())),
        );

        expect(
          fs.file('build/ios_integ/patrol_test_discovery_mode').existsSync(),
          isFalse,
        );
      });

      test('preparing discovery keeps the mode for a reused build', () async {
        modeFile().writeAsStringSync('runtime');

        await iosTestBackend.prepareTestDiscovery(
          IOSAppOptions(
            flutter: const FlutterAppOptions(
              command: FlutterCommand('flutter'),
              target: 'patrol_test/test_bundle.dart',
              flavor: null,
              buildMode: BuildMode.debug,
              dartDefines: {},
              dartDefineFromFilePaths: [],
              buildName: null,
              buildNumber: null,
            ),
            scheme: 'Runner',
            configuration: 'Debug',
            simulator: true,
            osVersion: 'latest',
            appServerPort: 8080,
            testServerPort: 8081,
          ),
        );

        expect(
          fs
              .file('build/ios_integ/patrol_test_discovery_mode')
              .readAsStringSync(),
          'runtime',
        );
      });
    });

    group('includesGeneratedTests', () {
      test('finds #include and #import', () {
        expect(
          IOSTestBackend.includesGeneratedTests(
            '#include "PatrolGeneratedTests.inc"\n',
          ),
          isTrue,
        );
        expect(
          IOSTestBackend.includesGeneratedTests(
            '#import "PatrolGeneratedTests.inc"\n',
          ),
          isTrue,
        );
      });

      test('finds an angle-bracket include', () {
        expect(
          IOSTestBackend.includesGeneratedTests(
            '#include <PatrolGeneratedTests.inc>\n',
          ),
          isTrue,
        );
      });

      test('ignores a commented-out include', () {
        expect(
          IOSTestBackend.includesGeneratedTests(
            '// #include "PatrolGeneratedTests.inc"\n',
          ),
          isFalse,
        );
      });
    });
  });

  group('IOSTestBackend.isFromSimulatorApp', () {
    late IOSTestBackend iosTestBackend;
    late MockProcessManager processManager;

    // As printed by `xcrun simctl spawn <udid> log stream --type log`.
    String vmServiceLine(int pid) =>
        '2026-09-04 13:17:11.693981+0200 0x1cb243   Default     0x0      '
        '            $pid  0    Runner: (Flutter) flutter: The Dart VM '
        'service is listening on http://127.0.0.1:54296/4crAtS2Ux7w=/';

    // As printed by `xcrun simctl spawn <udid> launchctl list`.
    const launchctlList =
        'PID\tStatus\tLabel\n'
        '13320\t0\tUIKitApplication:com.apple.Spotlight[f014][rb-legacy]\n'
        '39258\t0\tUIKitApplication:com.example.app[c627][rb-legacy]\n'
        '41000\t0\tUIKitApplication:com.example.app.other[a1b2][rb-legacy]\n'
        '-\t0\tcom.apple.mobile.keybagd\n';

    late FakeProcess launchctl;

    void stubLaunchctl(String stdout, {int? exitCode = 0}) {
      when(() => processManager.start(any())).thenAnswer((_) async {
        launchctl = FakeProcess();
        if (exitCode != null) {
          launchctl.writeStdout(stdout);
          Timer.run(() => launchctl.exit(exitCode));
        }
        return launchctl;
      });
    }

    Future<bool> fromApp(String line) => iosTestBackend.isFromSimulatorApp(
      line,
      deviceId: 'SIM-ID',
      bundleId: 'com.example.app',
    );

    setUp(() {
      processManager = MockProcessManager();
      final fs = MemoryFileSystem.test();
      iosTestBackend = IOSTestBackend(
        processManager: processManager,
        platform: TestNativePlatform(),
        fs: fs,
        rootDirectory: fs.currentDirectory,
        parentDisposeScope: DisposeScope(),
        logger: FakeLogger(),
      );
    });

    test('accepts a line from the app', () async {
      stubLaunchctl(launchctlList);

      expect(await fromApp(vmServiceLine(39258)), isTrue);
      verify(
        () => processManager.start([
          'xcrun',
          'simctl',
          'spawn',
          'SIM-ID',
          'launchctl',
          'list',
        ]),
      ).called(1);
    });

    test('rejects a line from another app, one with a longer bundle ID '
        'included', () async {
      stubLaunchctl(launchctlList);

      expect(await fromApp(vmServiceLine(13320)), isFalse);
      expect(await fromApp(vmServiceLine(41000)), isFalse);
    });

    test('rejects a line printed while the app does not run', () async {
      stubLaunchctl(
        'PID\tStatus\tLabel\n'
        '13320\t0\tUIKitApplication:com.apple.Spotlight[f014][rb-legacy]\n',
      );

      expect(await fromApp(vmServiceLine(39258)), isFalse);
    });

    test('accepts the line when the apps cannot be told apart', () async {
      stubLaunchctl('', exitCode: 1);
      expect(await fromApp(vmServiceLine(13320)), isTrue);

      stubLaunchctl('PID\tStatus\tLabel\n-\t0\tcom.apple.mobile.keybagd\n');
      expect(await fromApp(vmServiceLine(13320)), isTrue);

      expect(
        await fromApp('flutter: The Dart VM service is listening on http://x/'),
        isTrue,
      );
    });

    test('accepts the line and kills launchctl when it does not answer in '
        'time', () async {
      stubLaunchctl('', exitCode: null);

      final ownApp = await iosTestBackend.isFromSimulatorApp(
        vmServiceLine(13320),
        deviceId: 'SIM-ID',
        bundleId: 'com.example.app',
        timeout: const Duration(milliseconds: 20),
      );

      expect(ownApp, isTrue);
      expect(launchctl.signals, [ProcessSignal.sigkill]);
    });
  });

  group('IOSTestBackend.extractAttachments', () {
    late IOSTestBackend iosTestBackend;
    late MockProcessManager processManager;
    late FileSystem fs;
    late Directory rootDirectory;

    setUp(() {
      processManager = MockProcessManager();
      fs = MemoryFileSystem.test();
      rootDirectory = fs.currentDirectory;

      iosTestBackend = IOSTestBackend(
        processManager: processManager,
        platform: TestNativePlatform(),
        fs: fs,
        rootDirectory: rootDirectory,
        parentDisposeScope: DisposeScope(),
        logger: FakeLogger(),
      );
    });

    /// Makes the mocked `xcresulttool export attachments` write [manifest] plus
    /// the given [files] (name -> bytes) into whatever `--output-path` it is
    /// given, mimicking the real tool.
    void stubExport({
      required List<Map<String, dynamic>> manifest,
      required Map<String, List<int>> files,
      int exitCode = 0,
    }) {
      when(
        () => processManager.run(any(), runInShell: any(named: 'runInShell')),
      ).thenAnswer((invocation) async {
        final args = (invocation.positionalArguments.first as List)
            .cast<String>();
        final outIndex = args.indexOf('--output-path');
        final outDir = fs.directory(args[outIndex + 1])
          ..createSync(recursive: true);
        if (exitCode == 0) {
          outDir
              .childFile('manifest.json')
              .writeAsStringSync(jsonEncode(manifest));
          files.forEach((name, bytes) {
            outDir.childFile(name).writeAsBytesSync(bytes);
          });
        }
        return ProcessResult(0, exitCode, '', '');
      });
    }

    Map<String, dynamic> attachment(
      String file,
      String name, {
      bool failure = false,
    }) => {
      'exportedFileName': file,
      'suggestedHumanReadableName': name,
      'isAssociatedWithFailure': failure,
    };

    test('keeps patrol-named and failure PNGs, drops the rest', () async {
      fs.directory('build/out.xcresult').createSync(recursive: true);
      stubExport(
        manifest: [
          {
            'testIdentifier': 'RunnerUITests/RunnerUITests/test_login',
            'attachments': [
              attachment('a', 'patrol_failure'),
              attachment('b', 'patrol_before_tap'),
              attachment('c', 'UI Snapshot', failure: true),
              attachment('d', 'UI Snapshot'),
              attachment('e', 'patrol_broken'),
              attachment('f', 'Screenshot', failure: true),
            ],
          },
        ],
        files: {
          'a': _pngBytes,
          'b': _pngBytes,
          // Failure-associated but a bplist element tree, not an image - dropped.
          'c': _bplistBytes,
          // Not patrol, not a failure - dropped.
          'd': _pngBytes,
          // Patrol-named but not a PNG - dropped.
          'e': _bplistBytes,
          // Not patrol-named, but a PNG XCTest attached to the failure - kept.
          'f': _pngBytes,
        },
      );

      await iosTestBackend.extractAttachments(
        xcresultPath: 'build/out.xcresult',
        screenshotsOutputDir: 'screenshots',
      );

      final testDir = rootDirectory
          .childDirectory('screenshots')
          .childDirectory('RunnerUITests_RunnerUITests_test_login');
      final saved = testDir.listSync().map((e) => e.basename).toList()..sort();
      expect(saved, [
        'Screenshot_0.png',
        'patrol_before_tap_0.png',
        'patrol_failure_0.png',
      ]);
    });

    test('names files after the attachment, not the export name', () async {
      fs.directory('build/out.xcresult').createSync(recursive: true);
      // What xcresulttool really suggests: `<name>_<n>_<UUID>.png`.
      stubExport(
        manifest: [
          {
            'testIdentifier': 'RunnerUITests/test_login',
            'attachments': [
              attachment(
                'a',
                'patrol_failure_0_8CCF158A-7BCA-4026-A773-B6FAF3C1196C.png',
              ),
              attachment(
                'b',
                'patrol_after_tap_0_E378A313-39AF-41D9-BF18-EFDC09DF1501.png',
              ),
              attachment(
                'c',
                'Screenshot_0_A1008077-3494-4600-88B0-79BE4561876A.png',
                failure: true,
              ),
              // The same tag again, and a tag that sanitizes to the same name.
              attachment(
                'd',
                'patrol_after_tap_1_0B0A1C52-0000-4000-8000-000000000001.png',
              ),
              attachment(
                'e',
                'patrol_after tap_0_0B0A1C52-0000-4000-8000-000000000002.png',
              ),
            ],
          },
        ],
        files: {
          'a': _pngBytes,
          'b': _pngBytes,
          'c': _pngBytes,
          'd': _pngBytes,
          'e': _pngBytes,
        },
      );

      await iosTestBackend.extractAttachments(
        xcresultPath: 'build/out.xcresult',
        screenshotsOutputDir: 'screenshots',
      );

      final testDir = rootDirectory
          .childDirectory('screenshots')
          .childDirectory('RunnerUITests_test_login');
      final saved = testDir.listSync().map((e) => e.basename).toList()..sort();
      expect(saved, [
        'Screenshot_0.png',
        'patrol_after_tap_0.png',
        'patrol_after_tap_1.png',
        'patrol_after_tap_2.png',
        'patrol_failure_0.png',
      ]);
    });

    test('keeps test ids that sanitize to the same name apart', () async {
      fs.directory('build/out.xcresult').createSync(recursive: true);
      stubExport(
        manifest: [
          {
            'testIdentifier': 'RunnerUITests/login+happy',
            'attachments': [attachment('a', 'patrol_failure')],
          },
          {
            'testIdentifier': 'RunnerUITests/login_happy',
            'attachments': [attachment('b', 'patrol_failure')],
          },
          // The same test reported again (e.g. a retry) must not overwrite.
          {
            'testIdentifier': 'RunnerUITests/login+happy',
            'attachments': [attachment('c', 'patrol_failure')],
          },
        ],
        files: {'a': _pngBytes, 'b': _pngBytes, 'c': _pngBytes},
      );

      await iosTestBackend.extractAttachments(
        xcresultPath: 'build/out.xcresult',
        screenshotsOutputDir: 'screenshots',
      );

      List<String> filesIn(String dir) {
        final files = rootDirectory
            .childDirectory('screenshots')
            .childDirectory(dir)
            .listSync();
        return files.map((e) => e.basename).toList()..sort();
      }

      expect(filesIn('RunnerUITests_login_happy'), [
        'patrol_failure_0.png',
        'patrol_failure_1.png',
      ]);
      expect(filesIn('RunnerUITests_login_happy_2'), ['patrol_failure_0.png']);
    });

    test(
      'clears stale screenshots and writes nothing when the bundle is missing',
      () async {
        // Left over from a previous run; must not pass for this run's.
        fs.file('screenshots/old_test/patrol_failure_0.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(_pngBytes);

        await iosTestBackend.extractAttachments(
          xcresultPath: 'build/missing.xcresult',
          screenshotsOutputDir: 'screenshots',
        );

        verifyNever(
          () => processManager.run(any(), runInShell: any(named: 'runInShell')),
        );
        expect(
          rootDirectory.childDirectory('screenshots').existsSync(),
          isFalse,
        );
      },
    );

    test('does not throw when xcresulttool is too old', () async {
      fs.directory('build/out.xcresult').createSync(recursive: true);
      stubExport(manifest: [], files: {}, exitCode: 1);

      await iosTestBackend.extractAttachments(
        xcresultPath: 'build/out.xcresult',
        screenshotsOutputDir: 'screenshots',
      );

      expect(rootDirectory.childDirectory('screenshots').existsSync(), isFalse);
    });

    test('saves screen recordings named like Android videos', () async {
      fs.directory('build/out.xcresult').createSync(recursive: true);
      stubExport(
        manifest: [
          {
            'testIdentifier':
                'RunnerUITests/login_test+logs+in+with+a+valid+password',
            'attachments': [
              attachment(
                'a.mp4',
                'Screen Recording 2026-08-04 at 08.49.20.mp4',
              ),
              attachment('b', 'Complete Issue Description.txt', failure: true),
              attachment('c', 'patrol_failure', failure: true),
            ],
          },
          {
            // Killed develop session: only a text stub, no real video.
            'testIdentifier': 'RunnerUITests/testPatrolDevelopSession',
            'attachments': [
              attachment('d.mp4', 'Screen Recording 2026-08-04 at 08.38.36'),
            ],
          },
        ],
        files: {
          'a.mp4': _mp4Bytes,
          'b': utf8.encode('Assertion Failure'),
          'c': _pngBytes,
          'd.mp4': _stubBytes,
        },
      );

      final saved = await iosTestBackend.extractAttachments(
        xcresultPath: 'build/out.xcresult',
        videoConfig: const VideoRecordingConfig(
          enabled: true,
          outputDirectory: 'videos',
        ),
        deviceId: 'ABCD-1234',
      );

      final files = rootDirectory
          .childDirectory('videos')
          .listSync()
          .map((e) => e.basename)
          .toList();
      expect(files, hasLength(1));
      expect(
        files.single,
        matches(
          RegExp(r'^patrol_logs_in_with_a_valid_password_ABCD-1234_\d+\.mp4$'),
        ),
      );
      expect(saved.single, endsWith(files.single));
      expect(
        rootDirectory
            .childDirectory('videos')
            .childFile(files.single)
            .readAsBytesSync(),
        _mp4Bytes,
      );
      // No screenshots dir was requested, so none is created.
      expect(rootDirectory.childDirectory('screenshots').existsSync(), isFalse);
    });

    /// What `patrol build ios` leaves after a build-time discovery build.
    void writeBuildTimeDiscoveryBuild() {
      fs.file('build/ios_integ/patrol_test_discovery_mode')
        ..createSync(recursive: true)
        ..writeAsStringSync('build-time');
    }

    void writeTestManifest(String contents) {
      fs.file('build/patrol/ios/patrol_test_manifest.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(contents);
    }

    const loginManifest = '''
{"group":{"name":"","type":"group","skip":false,"entries":[
  {"name":"login_test","type":"group","skip":false,"entries":[
    {"name":"logs in with a valid password","type":"test","skip":false}
  ]}
]}}
''';

    const staticSelector =
        'PatrolGeneratedTests_login_test/test_logs_in_with_a_valid_password';

    /// Extracts one recording of [testId] and returns the saved file name.
    Future<String> savedVideoFor(String testId) async {
      fs.directory('build/out.xcresult').createSync(recursive: true);
      stubExport(
        manifest: [
          {
            'testIdentifier': testId,
            'attachments': [
              attachment(
                'a.mp4',
                'Screen Recording 2026-08-04 at 08.49.20.mp4',
              ),
            ],
          },
        ],
        files: {'a.mp4': _mp4Bytes},
      );

      await iosTestBackend.extractAttachments(
        xcresultPath: 'build/out.xcresult',
        videoConfig: const VideoRecordingConfig(
          enabled: true,
          outputDirectory: 'videos',
        ),
        deviceId: 'sim',
      );

      return rootDirectory
          .childDirectory('videos')
          .listSync()
          .map((e) => e.basename)
          .single;
    }

    test('names static-runner recordings after the Dart test', () async {
      writeBuildTimeDiscoveryBuild();
      writeTestManifest(loginManifest);

      // What xcresult reports: `<class>/<method>`, without the target.
      expect(
        await savedVideoFor(staticSelector),
        matches(RegExp(r'^patrol_logs_in_with_a_valid_password_sim_\d+\.mp4$')),
      );
    });

    test('maps a static-runner id with a target prefix too', () async {
      writeBuildTimeDiscoveryBuild();
      writeTestManifest(loginManifest);

      expect(
        await savedVideoFor('RunnerUITests/$staticSelector'),
        matches(RegExp(r'^patrol_logs_in_with_a_valid_password_sim_\d+\.mp4$')),
      );
    });

    test('keeps a slash in a runtime-runner test name', () async {
      expect(
        await savedVideoFor('RunnerUITests/login_test+A/B+flow+works'),
        matches(RegExp(r'^patrol_A_B_flow_works_sim_\d+\.mp4$')),
      );
    });

    test('ignores the build manifest with the runtime runner', () async {
      writeTestManifest('not json');

      expect(
        await savedVideoFor('RunnerUITests/login_test+logs+in'),
        matches(RegExp(r'^patrol_logs_in_sim_\d+\.mp4$')),
      );
    });

    test(
      'saves static-runner videos when the manifest is unreadable',
      () async {
        writeBuildTimeDiscoveryBuild();
        writeTestManifest('{"group": 1}');

        expect(
          await savedVideoFor(staticSelector),
          matches(
            RegExp(r'^patrol_test_logs_in_with_a_valid_password_sim_\d+'),
          ),
        );
      },
    );

    test('ignores .mov attachments and leaves no export dir behind', () async {
      fs.directory('build/out.xcresult').createSync(recursive: true);
      stubExport(
        manifest: [
          {
            'testIdentifier': 'RunnerUITests/a_test+first',
            'attachments': [attachment('a.mov', 'Screen Recording.mov')],
          },
        ],
        files: {'a.mov': _mp4Bytes},
      );

      final saved = await iosTestBackend.extractAttachments(
        xcresultPath: 'build/out.xcresult',
        videoConfig: const _FixedNameVideoConfig(),
        deviceId: 'sim',
      );

      expect(saved, isEmpty);
      expect(fs.directory('build').listSync().map((e) => e.basename), [
        'out.xcresult',
      ]);
    });

    test('decodes a literal plus in a runtime-runner test name', () async {
      fs.directory('build/out.xcresult').createSync(recursive: true);
      stubExport(
        manifest: [
          {
            'testIdentifier': 'RunnerUITests/login_test+adds+1__PLUS__1',
            'attachments': [attachment('a.mp4', 'Screen Recording.mp4')],
          },
        ],
        files: {'a.mp4': _mp4Bytes},
      );

      await iosTestBackend.extractAttachments(
        xcresultPath: 'build/out.xcresult',
        videoConfig: const VideoRecordingConfig(
          enabled: true,
          outputDirectory: 'videos',
        ),
        deviceId: 'sim',
      );

      final files = rootDirectory
          .childDirectory('videos')
          .listSync()
          .map((e) => e.basename);
      expect(files.single, matches(RegExp(r'^patrol_adds_1_1_sim_\d+\.mp4$')));
    });

    test('a recording that fails to copy does not lose the others', () async {
      fs.directory('build/out.xcresult').createSync(recursive: true);
      // A directory in the way makes the first copy throw.
      fs.directory('videos/a_test_first.mp4').createSync(recursive: true);
      stubExport(
        manifest: [
          {
            'testIdentifier': 'RunnerUITests/a_test+first',
            'attachments': [attachment('a.mp4', 'Screen Recording.mp4')],
          },
          {
            'testIdentifier': 'RunnerUITests/a_test+second',
            'attachments': [attachment('b.mp4', 'Screen Recording.mp4')],
          },
        ],
        files: {'a.mp4': _mp4Bytes, 'b.mp4': _mp4Bytes},
      );

      final saved = await iosTestBackend.extractAttachments(
        xcresultPath: 'build/out.xcresult',
        videoConfig: const _FixedNameVideoConfig(),
        deviceId: 'sim',
      );

      expect(saved.single, endsWith('a_test_second.mp4'));
      expect(fs.file('videos/a_test_second.mp4').existsSync(), isTrue);
    });

    test('one export serves both screenshots and videos', () async {
      fs.directory('build/out.xcresult').createSync(recursive: true);
      stubExport(
        manifest: [
          {
            'testIdentifier': 'RunnerUITests/RunnerUITests/test_login',
            'attachments': [
              attachment(
                'a.mp4',
                'Screen Recording 2026-08-04 at 08.49.20.mp4',
              ),
              attachment('b', 'patrol_failure', failure: true),
            ],
          },
        ],
        files: {'a.mp4': _mp4Bytes, 'b': _pngBytes},
      );

      final saved = await iosTestBackend.extractAttachments(
        xcresultPath: 'build/out.xcresult',
        screenshotsOutputDir: 'screenshots',
        videoConfig: const VideoRecordingConfig(
          enabled: true,
          outputDirectory: 'videos',
        ),
        deviceId: 'sim',
      );

      verify(
        () => processManager.run(any(), runInShell: any(named: 'runInShell')),
      ).called(1);
      expect(saved, hasLength(1));
      expect(
        rootDirectory
            .childDirectory('screenshots')
            .childDirectory('RunnerUITests_RunnerUITests_test_login')
            .childFile('patrol_failure_0.png')
            .existsSync(),
        isTrue,
      );
    });
  });

  group('IOSTestBackend.writeRecordingXcTestRun', () {
    late IOSTestBackend iosTestBackend;
    late MockProcessManager processManager;
    late FileSystem fs;
    late Map<String, dynamic> plist;
    late int plutilExitCode;
    late int plistBuddyExitCode;
    late List<List<String>> plistBuddyCalls;
    late FakeLogger logger;
    String? plutilStdout;

    const products = 'build/ios_integ/Build/Products';
    const xctestrun = '$products/Runner_iphonesimulator26.4-arm64.xctestrun';
    const copy = '/$products/patrol_record_video_42.xctestrun';

    setUp(() {
      processManager = MockProcessManager();
      fs = MemoryFileSystem.test();
      fs.file(xctestrun)
        ..createSync(recursive: true)
        ..writeAsStringSync('original');
      plutilExitCode = 0;
      plistBuddyExitCode = 0;
      plistBuddyCalls = [];
      logger = FakeLogger();
      plutilStdout = null;
      iosTestBackend = IOSTestBackend(
        processManager: processManager,
        platform: TestNativePlatform(),
        fs: fs,
        rootDirectory: fs.currentDirectory,
        parentDisposeScope: DisposeScope(),
        logger: logger,
      );

      when(
        () => processManager.run(any(), runInShell: any(named: 'runInShell')),
      ).thenAnswer((invocation) async {
        final args = (invocation.positionalArguments.first as List)
            .cast<String>();
        if (args.first == 'plutil') {
          final stdout = plutilStdout ?? jsonEncode(plist);
          return ProcessResult(0, plutilExitCode, stdout, '');
        }
        plistBuddyCalls.add(args);
        return ProcessResult(0, plistBuddyExitCode, '', '');
      });
    });

    Future<String?> write() => iosTestBackend.writeRecordingXcTestRun(
      fs.file(xctestrun).absolute.path,
      timestamp: 42,
    );

    List<String> commands() {
      final args = plistBuddyCalls.single;
      return [
        for (var i = 0; i < args.length - 1; i++)
          if (args[i] == '-c') args[i + 1],
      ];
    }

    test('patches a copy of a format-1 xctestrun', () async {
      plist = {
        'RunnerUITests': {'SystemAttachmentLifetime': 'deleteOnSuccess'},
      };

      expect(await write(), copy);

      expect(commands(), [
        'Set :RunnerUITests:SystemAttachmentLifetime keepAlways',
        'Add :RunnerUITests:PreferredScreenCaptureFormat string screenRecording',
      ]);
      expect(plistBuddyCalls.single.last, copy);
      expect(fs.file(copy).readAsStringSync(), 'original');
      expect(fs.file(xctestrun).readAsStringSync(), 'original');
    });

    test('patches every runner target of a format-2 xctestrun '
        '(scheme with a test plan)', () async {
      plist = {
        'TestConfigurations': [
          {
            'TestTargets': [
              {
                'BlueprintName': 'RunnerTests',
                'SystemAttachmentLifetime': 'deleteOnSuccess',
              },
              {
                'BlueprintName': 'RunnerUITests',
                'SystemAttachmentLifetime': 'deleteOnSuccess',
                'PreferredScreenCaptureFormat': 'screenRecording',
              },
            ],
          },
          {
            'TestTargets': [
              {
                'BlueprintName': 'RunnerUITests',
                'SystemAttachmentLifetime': 'keepNever',
                'PreferredScreenCaptureFormat': 'screenshots',
              },
            ],
          },
        ],
      };

      expect(await write(), copy);

      const first = 'TestConfigurations:0:TestTargets:1';
      const second = 'TestConfigurations:1:TestTargets:0';
      expect(commands(), [
        'Set :$first:SystemAttachmentLifetime keepAlways',
        'Set :$second:SystemAttachmentLifetime keepAlways',
        'Set :$second:PreferredScreenCaptureFormat screenRecording',
      ]);
    });

    test('writes no copy when the original already keeps recordings', () async {
      plist = {
        'RunnerUITests': {
          'SystemAttachmentLifetime': 'keepAlways',
          'PreferredScreenCaptureFormat': 'screenRecording',
        },
      };

      expect(await write(), isNull);
      expect(plistBuddyCalls, isEmpty);
      expect(fs.file(copy).existsSync(), isFalse);
    });

    test('writes no copy when the runner target is not found', () async {
      plist = {
        'TestConfigurations': [
          {
            'TestTargets': [
              {'BlueprintName': 'Other'},
            ],
          },
        ],
      };

      expect(await write(), isNull);
      expect(plistBuddyCalls, isEmpty);
      expect(fs.file(copy).existsSync(), isFalse);
      expect(logger.warnings.single, contains('Could not find RunnerUITests'));
    });

    test('writes no copy when plutil fails', () async {
      plist = {};
      plutilExitCode = 1;

      expect(await write(), isNull);
      expect(plistBuddyCalls, isEmpty);
      expect(logger.warnings.single, contains('Could not read the xctestrun'));
    });

    test('writes no copy when plutil prints no JSON', () async {
      plist = {};
      plutilStdout = 'not json';

      expect(await write(), isNull);
      expect(plistBuddyCalls, isEmpty);
      expect(logger.warnings.single, contains('Could not read the xctestrun'));
    });

    test('returns null instead of throwing when the copy fails', () async {
      plist = {
        'RunnerUITests': {'SystemAttachmentLifetime': 'deleteOnSuccess'},
      };
      // A directory in the copy's place makes copySync throw.
      fs.directory(copy).createSync(recursive: true);

      expect(await write(), isNull);
      expect(plistBuddyCalls, isEmpty);
      expect(fs.file(xctestrun).readAsStringSync(), 'original');
    });

    test('deletes the copy when PlistBuddy fails', () async {
      plist = {
        'RunnerUITests': {'SystemAttachmentLifetime': 'deleteOnSuccess'},
      };
      plistBuddyExitCode = 1;

      expect(await write(), isNull);
      expect(fs.file(copy).existsSync(), isFalse);
    });

    test('a leftover copy is never picked as the xctestrun', () async {
      fs.file(copy).createSync();

      final found = await iosTestBackend.xcTestRunPath(
        real: false,
        scheme: 'Runner',
        sdkVersion: '26.4',
      );

      expect(fs.path.normalize(found), fs.file(xctestrun).absolute.path);
    });
  });

  group('IOSTestBackend.iosMajorVersion', () {
    test('reads simulator runtimes and device versions', () {
      expect(
        IOSTestBackend.iosMajorVersion(
          'com.apple.CoreSimulator.SimRuntime.iOS-16-2',
        ),
        16,
      );
      expect(IOSTestBackend.iosMajorVersion('iOS 26.3 23D127'), 26);
      expect(IOSTestBackend.iosMajorVersion('iOS 12.1'), 12);
      expect(IOSTestBackend.iosMajorVersion('iOS unknown version'), isNull);
      expect(IOSTestBackend.iosMajorVersion(null), isNull);
    });
  });

  group('IOSTestBackend.iosVideoSource', () {
    late IOSTestBackend iosTestBackend;
    late MockProcessManager processManager;
    late FakeLogger logger;
    late String xcodeVersion;

    const xcode15 = 'Xcode 15.4\nBuild version 15F31d';
    const ios16Simulator = 'com.apple.CoreSimulator.SimRuntime.iOS-16-2';
    const ios17Simulator = 'com.apple.CoreSimulator.SimRuntime.iOS-17-0';
    const ios16Device = 'iOS 16.7 20H19';

    Device device({required bool real, String? sdk}) => Device(
      name: 'iPhone',
      id: 'UDID',
      targetPlatform: TargetPlatform.iOS,
      real: real,
      sdk: sdk,
    );

    setUp(() {
      processManager = MockProcessManager();
      logger = FakeLogger();
      xcodeVersion = 'Xcode 26.4\nBuild version 17E192';
      iosTestBackend = IOSTestBackend(
        processManager: processManager,
        platform: TestNativePlatform(),
        fs: MemoryFileSystem.test(),
        rootDirectory: MemoryFileSystem.test().currentDirectory,
        parentDisposeScope: DisposeScope(),
        logger: logger,
      );
      when(
        () => processManager.run(any(), runInShell: any(named: 'runInShell')),
      ).thenAnswer((_) async => ProcessResult(0, 0, xcodeVersion, ''));
    });

    Future<IOSVideoSource?> sourceFor(
      Device device, {
      bool interruptible = false,
    }) => iosTestBackend.iosVideoSource(device, interruptible: interruptible);

    test('takes videos from the .xcresult on Xcode 16+ and iOS 17+', () async {
      expect(
        await sourceFor(device(real: false, sdk: ios17Simulator)),
        IOSVideoSource.xcresult,
      );
      expect(
        await sourceFor(device(real: true, sdk: 'iOS 26.3 23D127')),
        IOSVideoSource.xcresult,
      );
      expect(
        await sourceFor(device(real: true)),
        IOSVideoSource.xcresult,
        reason: 'an unknown iOS version is treated as current',
      );
      expect(logger.warnings, isEmpty);
    });

    test('records an iOS 16 simulator with simctl', () async {
      expect(
        await sourceFor(device(real: false, sdk: ios16Simulator)),
        IOSVideoSource.simctl,
      );
      expect(logger.warnings, isEmpty);
      verifyNever(
        () => processManager.run(any(), runInShell: any(named: 'runInShell')),
      );
    });

    test('records a simulator with simctl on Xcode older than 16', () async {
      xcodeVersion = xcode15;

      expect(
        await sourceFor(device(real: false, sdk: ios17Simulator)),
        IOSVideoSource.simctl,
      );
      expect(logger.warnings, isEmpty);
    });

    test('warns that an iOS 16 physical device needs iOS 17', () async {
      expect(await sourceFor(device(real: true, sdk: ios16Device)), isNull);
      expect(logger.warnings.single, contains('requires iOS 17 or newer'));
      verifyNever(
        () => processManager.run(any(), runInShell: any(named: 'runInShell')),
      );
    });

    test('warns that a physical device needs Xcode 16', () async {
      xcodeVersion = xcode15;

      expect(await sourceFor(device(real: true, sdk: 'iOS 26.3')), isNull);
      expect(logger.warnings.single, contains('requires Xcode 16 or newer'));
    });

    test('records with simctl in patrol develop', () async {
      expect(
        await sourceFor(
          device(real: false, sdk: ios17Simulator),
          interruptible: true,
        ),
        IOSVideoSource.simctl,
      );
      verifyNever(
        () => processManager.run(any(), runInShell: any(named: 'runInShell')),
      );
    });
  });

  group('IOSTestBackend.execute', () {
    late IOSTestBackend iosTestBackend;
    late MockProcessManager processManager;
    late FileSystem fs;
    late String xcodeVersion;
    late int xcodebuildExitCode;
    late bool xcodebuildStartThrows;
    List<String>? xcodebuildArgs;
    bool? xctestrunExistedAtStart;

    const products = 'build/ios_integ/Build/Products';
    const xctestrun = '/$products/Runner_iphoneos26.4-arm64.xctestrun';
    const device = Device(
      name: 'iPhone',
      id: 'UDID',
      targetPlatform: TargetPlatform.iOS,
      real: true,
    );
    final options = IOSAppOptions(
      flutter: const FlutterAppOptions(
        command: FlutterCommand('flutter'),
        target: 'patrol_test/test_bundle.dart',
        flavor: null,
        buildMode: BuildMode.debug,
        dartDefines: {},
        dartDefineFromFilePaths: [],
        buildName: null,
        buildNumber: null,
      ),
      bundleId: 'com.company.app',
      scheme: 'Runner',
      configuration: 'Debug',
      simulator: false,
      osVersion: 'latest',
      appServerPort: 8080,
      testServerPort: 8081,
    );
    const recordVideo = VideoRecordingConfig(
      enabled: true,
      outputDirectory: 'videos',
    );

    MockProcess fakeProcess(Future<int> exitCode) {
      final process = MockProcess();
      when(() => process.stdout).thenAnswer((_) => const Stream.empty());
      when(() => process.stderr).thenAnswer((_) => const Stream.empty());
      when(() => process.exitCode).thenAnswer((_) => exitCode);
      when(() => process.kill(any())).thenReturn(true);
      return process;
    }

    setUpAll(() => registerFallbackValue(ProcessSignal.sigterm));

    setUp(() {
      processManager = MockProcessManager();
      fs = MemoryFileSystem.test();
      fs.file(xctestrun)
        ..createSync(recursive: true)
        ..writeAsStringSync('original');
      xcodeVersion = 'Xcode 26.4\nBuild version 17E192';
      xcodebuildExitCode = 0;
      xcodebuildStartThrows = false;
      xcodebuildArgs = null;
      xctestrunExistedAtStart = null;
      iosTestBackend = IOSTestBackend(
        processManager: processManager,
        platform: TestNativePlatform(environment: {}),
        fs: fs,
        rootDirectory: fs.currentDirectory,
        parentDisposeScope: DisposeScope(),
        logger: FakeLogger(),
      );

      when(
        () => processManager.run(any(), runInShell: any(named: 'runInShell')),
      ).thenAnswer((invocation) async {
        final args = (invocation.positionalArguments.first as List)
            .cast<String>();
        final stdout = switch (args) {
          ['xcodebuild', '-showsdks', ...] =>
            '[{"platform":"iphonesimulator","sdkVersion":"26.4"}]',
          ['xcodebuild', '-version'] => xcodeVersion,
          ['plutil', ...] =>
            '{"RunnerUITests":{"SystemAttachmentLifetime":"deleteOnSuccess"}}',
          _ => '',
        };
        return ProcessResult(0, 0, stdout, '');
      });

      when(
        () => processManager.start(
          any(),
          runInShell: any(named: 'runInShell'),
          environment: any(named: 'environment'),
          workingDirectory: any(named: 'workingDirectory'),
        ),
      ).thenAnswer((invocation) async {
        final args = (invocation.positionalArguments.first as List)
            .cast<String>();
        if (args.first != 'xcodebuild') {
          return fakeProcess(Completer<int>().future);
        }
        xcodebuildArgs = args;
        xctestrunExistedAtStart = fs
            .file(args[args.indexOf('-xctestrun') + 1])
            .existsSync();
        if (xcodebuildStartThrows) {
          throw const ProcessException('xcodebuild', []);
        }
        return fakeProcess(Future.value(xcodebuildExitCode));
      });
    });

    Future<void> execute({
      VideoRecordingConfig? videoConfig,
      bool interruptible = false,
      Device target = device,
    }) => iosTestBackend.execute(
      options,
      target,
      interruptible: interruptible,
      showFlutterLogs: false,
      hideTestSteps: true,
      clearTestSteps: false,
      videoConfig: videoConfig,
    );

    String passedXcTestRun() => fs.path.normalize(
      xcodebuildArgs![xcodebuildArgs!.indexOf('-xctestrun') + 1],
    );

    void verifyXcTestRunUntouched() {
      verifyNever(
        () => processManager.run(
          any(that: contains('plutil')),
          runInShell: any(named: 'runInShell'),
        ),
      );
      expect(passedXcTestRun(), xctestrun);
    }

    void verifyCopyRemoved() {
      expect(fs.directory(products).listSync().map((e) => e.basename), [
        'Runner_iphoneos26.4-arm64.xctestrun',
      ]);
      expect(fs.file(xctestrun).readAsStringSync(), 'original');
    }

    test('runs patrol test --record-video against a patched copy', () async {
      await execute(videoConfig: recordVideo);

      expect(passedXcTestRun(), endsWith('.xctestrun'));
      expect(passedXcTestRun(), isNot(xctestrun));
      expect(xctestrunExistedAtStart, isTrue);
      verifyCopyRemoved();
    });

    test('removes the copy when xcodebuild fails', () async {
      xcodebuildExitCode = 65;

      await expectLater(
        execute(videoConfig: recordVideo),
        throwsA(isA<ToolExit>()),
      );

      expect(passedXcTestRun(), isNot(xctestrun));
      verifyCopyRemoved();
    });

    test('removes the copy when xcodebuild does not start', () async {
      xcodebuildStartThrows = true;

      await expectLater(
        execute(videoConfig: recordVideo),
        throwsA(isA<ProcessException>()),
      );

      expect(passedXcTestRun(), isNot(xctestrun));
      verifyCopyRemoved();
    });

    test('leaves the xctestrun alone without --record-video', () async {
      await execute();

      verifyXcTestRunUntouched();
    });

    test('leaves the xctestrun alone in patrol develop', () async {
      await execute(videoConfig: recordVideo, interruptible: true);

      verifyXcTestRunUntouched();
    });

    test('leaves the xctestrun alone on a physical iOS 16 device', () async {
      await execute(
        videoConfig: recordVideo,
        target: const Device(
          name: 'iPhone',
          id: 'UDID',
          targetPlatform: TargetPlatform.iOS,
          real: true,
          sdk: 'iOS 16.7 20H19',
        ),
      );

      verifyXcTestRunUntouched();
    });

    test('leaves the xctestrun alone with Xcode older than 16', () async {
      xcodeVersion = 'Xcode 15.4\nBuild version 15F31d';

      await execute(videoConfig: recordVideo);

      verifyXcTestRunUntouched();
    });
  });
}

/// Names each video after its test only, so tests can predict the file name.
class _FixedNameVideoConfig extends VideoRecordingConfig {
  const _FixedNameVideoConfig()
    : super(enabled: true, outputDirectory: 'videos');

  @override
  String generateVideoFilename({
    required String deviceId,
    required String testName,
  }) => '${testName.replaceAll(' ', '_')}.mp4';
}

class FakeProcessManager extends Fake implements ProcessManager {}

class MockProcessManager extends Mock implements ProcessManager {}

class FakeLogger extends Fake implements Logger {
  @override
  void detail(String? message, {String? Function(String?)? style}) {}

  @override
  void info(String? message, {String? Function(String?)? style}) {}

  @override
  ProgressTask task(String message) => FakeProgressTask();

  @override
  R routeStdout<R>(R Function() body) => body();

  final warnings = <String>[];

  @override
  void warn(
    String? message, {
    String tag = 'WARN',
    String? Function(String?)? style,
  }) => warnings.add(message ?? '');
}

class FakeProgressTask extends Fake implements ProgressTask {
  @override
  void complete([String? update]) {}

  @override
  void fail([String? update]) {}
}
