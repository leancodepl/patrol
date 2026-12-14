import 'dart:convert';
import 'dart:io' show ProcessResult;

import 'package:dispose_scope/dispose_scope.dart';
import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/android/android_test_backend.dart';
import 'package:patrol_cli/src/android/android_test_codegen.dart';
import 'package:patrol_cli/src/android/multi_device_coordinator.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:platform/platform.dart';
import 'package:test/test.dart';

import '../src/fixtures.dart';
import '../src/mocks.dart';

void main() {
  group('AndroidTestBackend', () {
    const prebuiltOptions = AndroidAppOptions(
      flutter: FlutterAppOptions(
        command: FlutterCommand('flutter'),
        target: 'patrol_test/test_bundle.dart',
        buildMode: BuildMode.debug,
        flavor: null,
        buildName: null,
        buildNumber: null,
        dartDefines: {},
        dartDefineFromFilePaths: [],
      ),
      packageName: 'sample.app.dev',
      appServerPort: 1,
      testServerPort: 2,
      uninstall: false,
    );

    late AndroidTestBackend androidTestBackend;
    late MockAdb adb;
    late MockProcessManager processManager;
    late MockProcess process;
    late MockLogger logger;
    late FileSystem fs;
    late Directory rootDirectory;

    setUp(() {
      adb = MockAdb();
      processManager = MockProcessManager();
      process = MockProcess();
      logger = MockLogger();
      fs = MemoryFileSystem.test();
      rootDirectory = fs.currentDirectory;

      androidTestBackend = AndroidTestBackend(
        adb: adb,
        processManager: processManager,
        platform: FakePlatform(operatingSystem: 'linux'),
        rootDirectory: rootDirectory,
        parentDisposeScope: DisposeScope(),
        logger: logger,
      );

      when(
        () => process.stdout,
      ).thenAnswer((_) => const Stream<List<int>>.empty());
      when(
        () => process.stderr,
      ).thenAnswer((_) => const Stream<List<int>>.empty());
      when(() => process.exitCode).thenAnswer((_) async => 0);

      when(
        () => processManager.start(any(), runInShell: any(named: 'runInShell')),
      ).thenAnswer((_) async => process);
    });

    group('pullDeviceScreenshots', () {
      test(
        'pulls the device screenshots dir into the output dir and removes it '
        'on success',
        () async {
          when(
            () => adb.pull(
              source: any(named: 'source'),
              destination: any(named: 'destination'),
              device: any(named: 'device'),
            ),
          ).thenAnswer((_) async => ProcessResult(0, 0, '', ''));
          when(
            () => adb.remove(
              any(),
              device: any(named: 'device'),
              recursive: any(named: 'recursive'),
            ),
          ).thenAnswer((_) async => ProcessResult(0, 0, '', ''));

          await androidTestBackend.pullDeviceScreenshots(
            androidDevice,
            'my_shots',
          );

          // Pulled straight into the requested output dir (not its parent), so
          // a custom basename is honored.
          final expectedDest = rootDirectory.childDirectory('my_shots').path;
          verify(
            () => adb.pull(
              source: '/sdcard/Download/screenshots',
              destination: expectedDest,
              device: androidDeviceId,
            ),
          ).called(1);
          verify(
            () => adb.remove(
              '/sdcard/Download/screenshots',
              device: androidDeviceId,
              recursive: true,
            ),
          ).called(1);
        },
      );

      test(
        'does not throw and skips removal when nothing was captured',
        () async {
          when(
            () => adb.pull(
              source: any(named: 'source'),
              destination: any(named: 'destination'),
              device: any(named: 'device'),
            ),
          ).thenAnswer((_) async => ProcessResult(0, 1, '', 'No such file'));

          await androidTestBackend.pullDeviceScreenshots(
            androidDevice,
            'screenshots',
          );

          // No `rm` after a failed pull (nothing to clean up).
          verify(
            () => adb.pull(
              source: any(named: 'source'),
              destination: any(named: 'destination'),
              device: any(named: 'device'),
            ),
          ).called(1);
          verifyNever(
            () => adb.remove(
              any(),
              device: any(named: 'device'),
              recursive: any(named: 'recursive'),
            ),
          );
        },
      );
    });

    group('executeWithoutBuilding', () {
      const manifestPath = '/build/patrol/patrol_test_manifest.json';
      const first = 'sample.app.PatrolGeneratedTests_z_test#test_tap';
      const second = 'sample.app.PatrolGeneratedTests_z_test#test_tap_1';
      const third = 'sample.app.PatrolGeneratedTests_a_test#test_open';
      late List<String> selectors;
      late List<String> installs;
      late Map<String, String> results;
      late String instrumentation;

      MockProcess testProcess(String output) {
        final result = MockProcess();
        when(
          () => result.stdout,
        ).thenAnswer((_) => Stream.value(utf8.encode(output)));
        when(() => result.stderr).thenAnswer((_) => const Stream.empty());
        when(() => result.exitCode).thenAnswer((_) async => 0);
        return result;
      }

      Future<void> run({
        List<String> only = const [],
        MultiDeviceCoordinator? coordinator,
        String? flavor,
      }) => androidTestBackend.executeWithoutBuilding(
        prebuiltOptions,
        androidDevice,
        flavor: flavor,
        showFlutterLogs: false,
        hideTestSteps: false,
        clearTestSteps: false,
        onlyTests: only,
        participant: coordinator == null
            ? null
            : (name: 'A', coordinator: coordinator),
      );

      setUp(() {
        selectors = [];
        installs = [];
        results = {};
        instrumentation = '';
        fs.file(manifestPath)
          ..createSync(recursive: true)
          ..writeAsStringSync('''
{"group":{"entries":[
  {"name":"z_test","type":"group","entries":[
    {"name":"tap!","type":"test","skip":false},
    {"name":"tap?","type":"test","skip":false}
  ]},
  {"name":"a_test","type":"group","entries":[
    {"name":"open","type":"test","skip":false}
  ]}
]}}
''');
        fs.file(
            '/android/app/src/androidTest/java/sample/app/MainActivityTest.java',
          )
          ..createSync(recursive: true)
          ..writeAsStringSync('''
package sample.app;
import pl.leancode.patrol.PatrolJUnitRunner;
public class MainActivityTest {}
''');
        AndroidTestCodegen(fs).generate(
          manifestPath: manifestPath,
          androidDir: fs.directory('/android'),
        );
        for (final apk in ['app.apk', 'app-androidTest.apk']) {
          fs
              .file('/build/app/outputs/apk/debug/$apk')
              .createSync(recursive: true);
        }
        when(() => logger.task(any())).thenReturn(MockTask());
        when(() => processManager.run(any(), runInShell: true)).thenAnswer((
          call,
        ) async {
          final cmd = (call.positionalArguments.first as List).cast<String>();
          if (cmd.contains('install')) {
            installs.add(cmd.last);
          } else if (cmd.last == 'instrumentation') {
            return ProcessResult(0, 0, instrumentation, '');
          }
          return ProcessResult(0, 0, '', '');
        });
        when(() => process.kill()).thenReturn(true);
        when(
          () => adb.logcat(
            device: androidDeviceId,
            arguments: any(named: 'arguments'),
            filter: any(named: 'filter'),
          ),
        ).thenAnswer((_) async => process);
        when(
          () => adb.instrument(
            device: androidDeviceId,
            packageName: 'sample.app.dev.test',
            intentClass: 'pl.leancode.patrol.PatrolJUnitRunner',
            arguments: any(named: 'arguments'),
          ),
        ).thenAnswer((call) async {
          final args = call.namedArguments[#arguments] as Map<String, String>;
          final selector = args['class']!;
          selectors.add(selector);
          return testProcess(results[selector] ?? 'OK (1 test)');
        });
      });

      test(
        'installs once and launches each method in manifest order',
        () async {
          await run();
          expect(selectors, [first, second, third]);
          expect(installs, [
            '/build/app/outputs/apk/debug/app.apk',
            '/build/app/outputs/apk/debug/app-androidTest.apk',
          ]);
          verify(
            () => logger.info(any(that: contains('Test summary:'))),
          ).called(1);
        },
      );

      test(
        'expands --only files without repeating overlapping methods',
        () async {
          await run(
            only: ['patrol_test/z_test.dart', 'z_test tap!', 'missing'],
          );
          expect(selectors, [first, second]);
          verify(() => logger.warn(any(that: contains('missing')))).called(1);
        },
      );

      test(
        'keeps generated method suffixes when selecting a single test',
        () async {
          await run(only: ['z_test tap?']);
          expect(selectors, [second]);
        },
      );

      test('rejects an unmatched selection before installing', () async {
        await expectLater(run(only: ['missing']), throwsA(isA<ToolExit>()));
        expect(installs, isEmpty);
      });

      test('rejects a missing manifest before installing', () async {
        fs.file(manifestPath).deleteSync();
        await expectLater(run(), throwsA(isA<ToolExit>()));
        expect(installs, isEmpty);
      });

      test(
        'helper APKs alone do not enable orchestration on older builds',
        () async {
          final dir = androidTestBackend.androidTestUtilDirectory;
          dir.childFile('orchestrator-1.5.1.apk').createSync(recursive: true);
          dir.childFile('test-services-1.5.0.apk').createSync();
          await run(only: ['a_test open']);
          expect(selectors, [third]);
        },
      );

      group('Android Test Orchestrator', () {
        late List<String> commands;
        late String output;

        void exportSettings(String variant, bool clearPackageData) {
          final dir = androidTestBackend.androidTestUtilDirectory;
          dir.childFile('$variant.orchestrator')
            ..createSync(recursive: true)
            ..writeAsStringSync('$clearPackageData');
        }

        setUp(() {
          commands = [];
          output = 'OK (1 test)';
          when(() => processManager.start(any())).thenAnswer((call) async {
            final command = (call.positionalArguments.first as List)
                .cast<String>();
            expect(command.take(4), ['adb', '-s', androidDeviceId, 'shell']);
            commands.add(command.last);
            return testProcess(output);
          });
        });

        test(
          'runs the selected methods with the built flavor and device runner',
          () async {
            exportSettings('prodDebug', true);
            exportSettings('debug', false);
            instrumentation =
                'instrumentation:custom.test/example.CustomRunner (target=sample.app.dev)';
            for (final apk in ['app.apk', 'app-androidTest.apk']) {
              fs
                  .file('/build/app/outputs/apk/prod/debug/$apk')
                  .createSync(recursive: true);
            }
            await run(
              flavor: 'prod',
              only: ['patrol_test/z_test.dart', 'z_test tap!'],
            );
            expect(commands, hasLength(2));
            for (final (i, method) in [first, second].indexed) {
              expect(
                commands[i],
                r'CLASSPATH=$(pm path androidx.test.services) app_process / '
                'androidx.test.services.shellexecutor.ShellMain am instrument -w '
                "-e targetInstrumentation 'custom.test/example.CustomRunner' "
                '-e clearPackageData true '
                "-e class '$method' "
                'androidx.test.orchestrator/.AndroidTestOrchestrator',
              );
            }
            expect(installs, hasLength(2));
          },
        );

        test('keeps app data when clearing is disabled', () async {
          exportSettings('debug', false);
          await run(only: ['a_test open']);
          expect(commands.single, contains('-e clearPackageData false'));
          expect(commands.single, contains(third));
        });

        test(
          'reports an orchestration failure without rerunning directly',
          () async {
            exportSettings('debug', true);
            output = 'INSTRUMENTATION_FAILED';
            await expectLater(
              run(only: ['a_test open']),
              throwsA(isA<Exception>()),
            );
            expect(commands, hasLength(1));
            expect(selectors, isEmpty);
          },
        );
      });

      test('stops coordinated runs at the first failing method', () async {
        final coordinator = await MultiDeviceCoordinator.start(['A', 'B']);
        addTearDown(coordinator.close);
        results[second] = 'FAILURES!!!';
        await expectLater(
          run(coordinator: coordinator),
          throwsA(isA<Exception>()),
        );
        expect(selectors, [first, second]);
      });

      for (final output in ['FAILURES!!!', 'OK (0 tests)']) {
        test('reports $output even if subsequent methods pass', () async {
          results[first] = output;
          await expectLater(
            run(),
            throwsA(
              isA<Exception>().having(
                (e) => e.toString(),
                'message',
                contains(first),
              ),
            ),
          );
          expect(selectors, [first, second, third]);
        });
      }
    });

    group('installTestUtilApks', () {
      late List<List<String>> runs;

      void stubAdb({
        String sdk = '34',
        int appopsExitCode = 0,
        int installExitCode = 0,
      }) {
        runs = [];
        when(
          () => processManager.run(any(), runInShell: any(named: 'runInShell')),
        ).thenAnswer((invocation) async {
          final cmd = (invocation.positionalArguments.first as List)
              .cast<String>();
          runs.add(cmd);
          return ProcessResult(
            0,
            cmd.contains('appops')
                ? appopsExitCode
                : cmd.contains('install')
                ? installExitCode
                : 0,
            cmd.contains('getprop') ? '$sdk\n' : '',
            '',
          );
        });
      }

      void createTestUtilApks(List<String> names) {
        final dir = androidTestBackend.androidTestUtilDirectory
          ..createSync(recursive: true);
        for (final name in names) {
          dir.childFile(name).createSync();
        }
      }

      List<List<String>> installs() =>
          runs.where((cmd) => cmd.contains('install')).toList();

      test(
        'installs every exported APK with -g and --force-queryable',
        () async {
          stubAdb();
          createTestUtilApks([
            'test-services-1.5.0.apk',
            'orchestrator-1.5.1.apk',
          ]);

          await androidTestBackend.installTestUtilApks(androidDevice);

          final dir = androidTestBackend.androidTestUtilDirectory;
          expect(installs(), [
            [
              'adb',
              '-s',
              androidDeviceId,
              'install',
              '-r',
              '-t',
              '-g',
              '--force-queryable',
              dir.childFile('orchestrator-1.5.1.apk').path,
            ],
            [
              'adb',
              '-s',
              androidDeviceId,
              'install',
              '-r',
              '-t',
              '-g',
              '--force-queryable',
              dir.childFile('test-services-1.5.0.apk').path,
            ],
          ]);
        },
      );

      test('omits --force-queryable below API 30', () async {
        stubAdb(sdk: '29');
        createTestUtilApks(['orchestrator-1.5.1.apk']);

        await androidTestBackend.installTestUtilApks(androidDevice);

        expect(installs().single, isNot(contains('--force-queryable')));
        expect(installs().single, contains('-g'));
      });

      test('lets test-services manage external storage on API 30+', () async {
        stubAdb();
        createTestUtilApks(['test-services-1.5.0.apk']);

        await androidTestBackend.installTestUtilApks(androidDevice);

        expect(
          runs.where((cmd) => cmd.contains('appops')).single,
          containsAllInOrder([
            'appops',
            'set',
            'androidx.test.services',
            'MANAGE_EXTERNAL_STORAGE',
            'allow',
          ]),
        );
      });

      test('omits -g below API 23', () async {
        stubAdb(sdk: '22');
        createTestUtilApks(['orchestrator-1.5.1.apk']);

        await androidTestBackend.installTestUtilApks(androidDevice);

        expect(installs().single, isNot(contains('-g')));
      });

      test('warns and continues when a helper APK fails to install', () async {
        stubAdb(installExitCode: 1);
        createTestUtilApks([
          'orchestrator-1.5.1.apk',
          'test-services-1.5.0.apk',
        ]);

        await androidTestBackend.installTestUtilApks(androidDevice);

        expect(installs(), hasLength(2));
        verify(
          () => logger.warn(any(that: contains('Failed to install'))),
        ).called(2);
      });

      test(
        'installs the app, the androidTest APK and then the helper APKs',
        () async {
          stubAdb();
          final apkDir = rootDirectory
              .childDirectory('build')
              .childDirectory('app')
              .childDirectory('outputs')
              .childDirectory('apk');
          final appApk =
              apkDir.childDirectory('debug').childFile('app-debug.apk')
                ..createSync(recursive: true);
          final testApk =
              apkDir
                  .childDirectory('androidTest')
                  .childDirectory('debug')
                  .childFile('app-debug-androidTest.apk')
                ..createSync(recursive: true);
          createTestUtilApks(['orchestrator-1.5.1.apk']);

          await androidTestBackend.installForRunWithoutBuilding(
            prebuiltOptions,
            androidDevice,
          );

          expect(installs().map((cmd) => cmd.last), [
            appApk.path,
            testApk.path,
            androidTestBackend.androidTestUtilDirectory
                .childFile('orchestrator-1.5.1.apk')
                .path,
          ]);
        },
      );

      test('warns when appops fails', () async {
        stubAdb(appopsExitCode: 1);
        createTestUtilApks(['test-services-1.5.0.apk']);

        await androidTestBackend.installTestUtilApks(androidDevice);

        verify(() => logger.warn(any(that: contains('appops')))).called(1);
      });

      test('skips appops below API 30', () async {
        stubAdb(sdk: '29');
        createTestUtilApks(['test-services-1.5.0.apk']);

        await androidTestBackend.installTestUtilApks(androidDevice);

        expect(runs.where((cmd) => cmd.contains('appops')), isEmpty);
      });

      test('installs nothing when the build exported no APKs', () async {
        stubAdb();
        createTestUtilApks([]);

        await androidTestBackend.installTestUtilApks(androidDevice);

        expect(runs, isEmpty);
      });

      test(
        'warns when the app declares androidTestUtil but nothing was exported',
        () async {
          stubAdb();
          rootDirectory
              .childDirectory('android')
              .childDirectory('app')
              .childFile('build.gradle.kts')
            ..createSync(recursive: true)
            ..writeAsStringSync(
              'dependencies { androidTestUtil("androidx.test:orchestrator") }',
            );

          await androidTestBackend.installTestUtilApks(androidDevice);

          expect(runs, isEmpty);
          verify(() => logger.warn(any())).called(1);
        },
      );

      test('stays silent when the app does not use androidTestUtil', () async {
        stubAdb();

        await androidTestBackend.installTestUtilApks(androidDevice);

        verifyNever(() => logger.warn(any()));
      });
    });

    group('prepareTestUtilExport', () {
      late File staleApk;

      setUp(() {
        staleApk = androidTestBackend.androidTestUtilDirectory.childFile(
          'orchestrator-1.4.0.apk',
        )..createSync(recursive: true);
      });

      test('clears the old export and writes the init script', () {
        final export = androidTestBackend.prepareTestUtilExport(
          emitTestManifest: true,
        );

        expect(staleApk.existsSync(), isFalse);
        expect(export, isNotNull);
        expect(fs.file(export!.initScript).existsSync(), isTrue);
        expect(
          export.outputDir,
          androidTestBackend.androidTestUtilDirectory.absolute.path,
        );
      });

      test('clears the old export and exports nothing without discovery', () {
        final export = androidTestBackend.prepareTestUtilExport(
          emitTestManifest: false,
        );

        expect(staleApk.existsSync(), isFalse);
        expect(export, isNull);
      });
    });

    group('buildApkConfigOnly', () {
      test('includes build flags when provided', () async {
        const flutterOptions = FlutterAppOptions(
          command: FlutterCommand('flutter'),
          target: 'patrol_test/test_bundle.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: '1.2.3',
          buildNumber: '123',
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        await androidTestBackend.buildApkConfigOnly(flutterOptions);

        verify(
          () => processManager.start([
            'flutter',
            'build',
            'apk',
            '--config-only',
            '--build-name',
            '1.2.3',
            '--build-number',
            '123',
            '-t',
            'patrol_test/test_bundle.dart',
          ], runInShell: true),
        );
      });

      test('does not include build flags when not provided', () async {
        const flutterOptions = FlutterAppOptions(
          command: FlutterCommand('flutter'),
          target: 'patrol_test/test_bundle.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        await androidTestBackend.buildApkConfigOnly(flutterOptions);

        verify(
          () => processManager.start([
            'flutter',
            'build',
            'apk',
            '--config-only',
            '-t',
            'patrol_test/test_bundle.dart',
          ], runInShell: true),
        );
      });

      test('includes only build name when build number is null', () async {
        const flutterOptions = FlutterAppOptions(
          command: FlutterCommand('flutter'),
          target: 'patrol_test/test_bundle.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: '1.2.3',
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        await androidTestBackend.buildApkConfigOnly(flutterOptions);

        verify(
          () => processManager.start([
            'flutter',
            'build',
            'apk',
            '--config-only',
            '--build-name',
            '1.2.3',
            '-t',
            'patrol_test/test_bundle.dart',
          ], runInShell: true),
        );
      });

      test('includes only build number when build name is null', () async {
        const flutterOptions = FlutterAppOptions(
          command: FlutterCommand('flutter'),
          target: 'patrol_test/test_bundle.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: '456',
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        await androidTestBackend.buildApkConfigOnly(flutterOptions);

        verify(
          () => processManager.start([
            'flutter',
            'build',
            'apk',
            '--config-only',
            '--build-number',
            '456',
            '-t',
            'patrol_test/test_bundle.dart',
          ], runInShell: true),
        );
      });

      test('throws exception when flutter build exits with non-zero code', () {
        const exitCode = 1;
        const exceptionMessage =
            'Exception: Failed to build APK config with exit code $exitCode';

        const flutterOptions = FlutterAppOptions(
          command: FlutterCommand('flutter'),
          target: 'patrol_test/test_bundle.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        when(() => process.exitCode).thenAnswer((_) async => exitCode);

        expect(
          () => androidTestBackend.buildApkConfigOnly(flutterOptions),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              exceptionMessage,
            ),
          ),
        );
      });
    });

    group('prepareSourcesForAttach', () {
      const flutterOptions = FlutterAppOptions(
        command: FlutterCommand('flutter'),
        target: 'patrol_test/test_bundle.dart',
        buildMode: BuildMode.debug,
        flavor: 'dev',
        buildName: null,
        buildNumber: null,
        dartDefines: {'FOO': 'bar'},
        dartDefineFromFilePaths: [],
      );

      setUp(() {
        when(() => logger.task(any())).thenReturn(MockTask());
      });

      // `flutter build bundle` defines no --flavor option and exits with a
      // usage error if it is passed one.
      test('never passes --flavor to flutter build bundle', () async {
        await androidTestBackend.prepareSourcesForAttach(flutterOptions);

        verify(
          () => processManager.start([
            'flutter',
            'build',
            'bundle',
            '--debug',
            '-t',
            'patrol_test/test_bundle.dart',
            '--dart-define',
            'FOO=bar',
          ], runInShell: true),
        );
      });

      test('skips the build when the registrant already exists', () async {
        rootDirectory
            .childDirectory('.dart_tool')
            .childDirectory('flutter_build')
            .childFile('dart_plugin_registrant.dart')
            .createSync(recursive: true);

        await androidTestBackend.prepareSourcesForAttach(flutterOptions);

        verifyNever(
          () =>
              processManager.start(any(), runInShell: any(named: 'runInShell')),
        );
      });
    });

    group('verifyAndroidSdkResolved', () {
      void writeLocalProperties(String contents) {
        rootDirectory.childDirectory('android').childFile('local.properties')
          ..createSync(recursive: true)
          ..writeAsStringSync(contents);
      }

      test('throws ToolExit when local.properties is missing', () {
        expect(
          androidTestBackend.verifyAndroidSdkResolved,
          throwsA(
            isA<ToolExit>().having(
              (e) => e.message,
              'message',
              contains("Couldn't locate the Android SDK"),
            ),
          ),
        );
      });

      test('throws ToolExit when sdk.dir is absent', () {
        writeLocalProperties('flutter.sdk=/opt/flutter\n');

        expect(
          androidTestBackend.verifyAndroidSdkResolved,
          throwsA(
            isA<ToolExit>().having(
              (e) => e.message,
              'message',
              contains("Couldn't locate the Android SDK"),
            ),
          ),
        );
      });

      test('throws ToolExit when sdk.dir is empty', () {
        writeLocalProperties('sdk.dir=\n');

        expect(
          androidTestBackend.verifyAndroidSdkResolved,
          throwsA(
            isA<ToolExit>().having(
              (e) => e.message,
              'message',
              contains("Couldn't locate the Android SDK"),
            ),
          ),
        );
      });

      test('throws ToolExit when sdk.dir points to a missing directory', () {
        writeLocalProperties('sdk.dir=/nonexistent/sdk\n');

        expect(
          androidTestBackend.verifyAndroidSdkResolved,
          throwsA(
            isA<ToolExit>().having(
              (e) => e.message,
              'message',
              contains('does not exist: /nonexistent/sdk'),
            ),
          ),
        );
      });

      test('passes when sdk.dir points to an existing directory', () {
        fs.directory('/android/sdk').createSync(recursive: true);
        writeLocalProperties(
          'flutter.sdk=/opt/flutter\nsdk.dir=/android/sdk\n',
        );

        expect(androidTestBackend.verifyAndroidSdkResolved, returnsNormally);
      });

      test('unescapes a Windows-style sdk.dir path', () {
        fs.directory(r'C:\Users\me\Android\sdk').createSync(recursive: true);
        writeLocalProperties(
          r'sdk.dir=C\:\\Users\\me\\Android\\sdk'
          '\n',
        );

        expect(androidTestBackend.verifyAndroidSdkResolved, returnsNormally);
      });
    });
  });
}
