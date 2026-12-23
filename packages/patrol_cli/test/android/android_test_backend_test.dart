import 'dart:convert';
import 'dart:io' show ProcessResult;

import 'package:dispose_scope/dispose_scope.dart';
import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/android/android_test_backend.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/report/report_config.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:patrol_log/patrol_log.dart';
import 'package:platform/platform.dart';
import 'package:test/test.dart';

import '../src/fixtures.dart';
import '../src/mocks.dart';

void main() {
  group('AndroidTestBackend', () {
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
            const AndroidAppOptions(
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
              appServerPort: 1,
              testServerPort: 2,
              uninstall: false,
            ),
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

    group('executeWithoutBuilding', () {
      const options = AndroidAppOptions(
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
        packageName: 'com.example',
        appServerPort: 1,
        testServerPort: 2,
        uninstall: false,
      );

      /// The exit code arrives before the [output] does.
      MockProcess processPrinting(String output) {
        final process = MockProcess();
        when(() => process.stdout).thenAnswer(
          (_) => Stream.fromFuture(
            Future.delayed(
              const Duration(milliseconds: 10),
              () => utf8.encode('$output\n'),
            ),
          ),
        );
        when(
          () => process.stderr,
        ).thenAnswer((_) => const Stream<List<int>>.empty());
        when(() => process.exitCode).thenAnswer((_) async => 0);
        when(process.kill).thenReturn(true);
        return process;
      }

      /// Runs one test and returns the JUnit report.
      Future<String> runWithReport({
        required bool testEnds,
        required String instrumentOutput,
      }) async {
        rootDirectory.childDirectory('android/app/src/androidTest/java')
          ..createSync(recursive: true)
          ..childFile('MainActivityTest.java').writeAsStringSync(
            'package com.example;\nclass MainActivityTest { PatrolJUnitRunner r; }',
          )
          ..childFile('PatrolGeneratedTests_app_test.java').createSync();
        for (final apk in [
          'debug/app-debug.apk',
          'androidTest/debug/app-debug-androidTest.apk',
        ]) {
          rootDirectory
              .childFile('build/app/outputs/apk/$apk')
              .createSync(recursive: true);
        }

        when(
          () => processManager.run(any(), runInShell: any(named: 'runInShell')),
        ).thenAnswer((_) async => ProcessResult(0, 0, '', ''));
        when(() => logger.task(any())).thenReturn(MockTask());

        final logcat = processPrinting(
          [
            for (final status in [
              TestEntryStatus.start,
              if (testEnds) TestEntryStatus.success,
            ])
              'PATROL_LOG ${jsonEncode(TestEntry(name: 'app_test signs in', status: status).toJson())}',
          ].join('\n'),
        );
        final instrument = processPrinting(instrumentOutput);
        when(
          () => adb.logcat(
            device: any(named: 'device'),
            arguments: any(named: 'arguments'),
            filter: any(named: 'filter'),
          ),
        ).thenAnswer((_) async => logcat);
        when(
          () => adb.instrument(
            packageName: any(named: 'packageName'),
            intentClass: any(named: 'intentClass'),
            device: any(named: 'device'),
            arguments: any(named: 'arguments'),
          ),
        ).thenAnswer((_) async => instrument);

        await androidTestBackend.executeWithoutBuilding(
          options,
          androidDevice,
          showFlutterLogs: false,
          hideTestSteps: false,
          clearTestSteps: false,
          reportConfig: const ReportConfig(
            htmlPath: 'report.html',
            junitPath: 'report.xml',
          ),
        );
        return rootDirectory.childFile('report.xml').readAsStringSync();
      }

      test(
        'passes a test whose end was not logged if the run passed',
        () async {
          final report = await runWithReport(
            testEnds: false,
            instrumentOutput: 'OK (1 test)',
          );

          expect(report, contains('tests="1" failures="0" errors="0"'));
          // `am instrument` writes no report of its own to link to.
          expect(
            rootDirectory.childFile('report.html').readAsStringSync(),
            isNot(contains('Platform report')),
          );
        },
      );

      test('reports a run that was cut off during a test', () async {
        final report = await runWithReport(
          testEnds: false,
          instrumentOutput: 'INSTRUMENTATION_ABORTED: System has crashed.',
        );

        expect(report, contains('tests="1" failures="0" errors="1"'));
        expect(report, isNot(contains('patrol.run')));
      });

      test('reports a run that was cut off between two tests', () async {
        final report = await runWithReport(
          testEnds: true,
          instrumentOutput: 'INSTRUMENTATION_ABORTED: System has crashed.',
        );

        expect(report, contains('tests="2" failures="0" errors="1"'));
        expect(report, contains('without confirming that the tests passed'));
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
