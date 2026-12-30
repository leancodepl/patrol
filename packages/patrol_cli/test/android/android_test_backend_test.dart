import 'dart:convert';
import 'dart:io' show ProcessResult;

import 'package:dispose_scope/dispose_scope.dart';
import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/android/android_test_backend.dart';
import 'package:patrol_cli/src/android/android_test_layout.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/reuse_build/android_kernel_swapper.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:platform/testing.dart';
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
        platform: TestNativePlatform(),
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

    test(
      'stops right away when asked after the backend was disposed',
      () async {
        final parent = DisposeScope();
        final backend = AndroidTestBackend(
          adb: adb,
          processManager: processManager,
          platform: TestNativePlatform(),
          rootDirectory: rootDirectory,
          parentDisposeScope: parent,
          logger: logger,
        );
        await parent.dispose();

        var stopped = false;
        backend.stopOnDispose(() async => stopped = true);

        expect(stopped, isTrue);
      },
    );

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
          for (final (apk, variant) in [
            (appApk, 'debug'),
            (testApk, 'debugAndroidTest'),
          ]) {
            apk.parent
                .childFile('output-metadata.json')
                .writeAsStringSync(
                  jsonEncode({
                    'applicationId': 'com.example',
                    'variantName': variant,
                    'elements': [
                      {'filters': <Object>[], 'outputFile': apk.basename},
                    ],
                  }),
                );
          }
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
              testLayout: AndroidTestLayout.inApp,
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

    group('executeReusedBuild', () {
      late List<List<String>> runs;

      Future<String> execute(AndroidTestLayout testLayout) async {
        fs.file('app.apk').createSync();
        fs.file('test.apk').createSync();
        fs.file('android/app/build.gradle.kts')
          ..createSync(recursive: true)
          ..writeAsStringSync(
            'testInstrumentationRunnerArguments["clearPackageData"] = "true"',
          );
        await androidTestBackend.executeReusedBuild(
          AndroidAppOptions(
            flutter: const FlutterAppOptions(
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
            testLayout: testLayout,
          ),
          androidDevice,
          apks: AndroidApks(app: fs.file('app.apk'), test: fs.file('test.apk')),
          showFlutterLogs: false,
          hideTestSteps: false,
          clearTestSteps: false,
        );
        final started = verify(
          () => processManager.start(captureAny()),
        ).captured.single;
        return (started as List<Object>).last as String;
      }

      setUp(() {
        when(() => logger.task(any())).thenReturn(MockTask());
        when(() => process.pid).thenReturn(1);
        when(() => process.kill()).thenReturn(true);
        when(
          () => adb.logcat(
            device: any(named: 'device'),
            arguments: any(named: 'arguments'),
            filter: any(named: 'filter'),
          ),
        ).thenAnswer((_) async => process);
        when(
          () => adb.uninstall(any(), device: any(named: 'device')),
        ).thenAnswer((_) async => ProcessResult(0, 0, '', ''));
        when(
          () => processManager.start(any()),
        ).thenAnswer((_) async => process);

        runs = [];
        when(
          () => processManager.run(any(), runInShell: any(named: 'runInShell')),
        ).thenAnswer((invocation) async {
          final cmd = (invocation.positionalArguments.first as List)
              .cast<String>();
          final firstInstall =
              cmd.contains('install') &&
              !runs.any((run) => run.last == cmd.last);
          runs.add(cmd);
          return firstInstall && !cmd.contains('-g')
              ? ProcessResult(0, 1, '', 'INSTALL_FAILED_UPDATE_INCOMPATIBLE')
              : ProcessResult(0, 0, '', '');
        });

        androidTestBackend.androidTestUtilDirectory
            .childFile('orchestrator-1.5.1.apk')
            .createSync(recursive: true);
      });

      test('uninstalls apps of another key by their built IDs', () async {
        for (final (apk, id) in [
          ('build/app/outputs/apk/debug/app-debug.apk', 'com.example.custom'),
          (
            'build/patrolTest/outputs/apk/debug/patrolTest-debug.apk',
            'com.example.tests',
          ),
        ]) {
          final file = fs.file(apk)..createSync(recursive: true);
          file.parent
              .childFile('output-metadata.json')
              .writeAsStringSync(
                jsonEncode({
                  'applicationId': id,
                  'variantName': 'debug',
                  'elements': [
                    {'outputFile': file.basename},
                  ],
                }),
              );
        }

        final command = await execute(AndroidTestLayout.selfInstrumenting);

        verify(
          () => adb.uninstall('com.example.custom', device: androidDeviceId),
        ).called(1);
        verify(
          () => adb.uninstall('com.example.tests', device: androidDeviceId),
        ).called(1);
        expect(command, contains('-e patrolAppId com.example.custom '));
        expect(
          command,
          contains('-e targetInstrumentation com.example.tests/'),
        );
      });

      test('installs the orchestrator the build exported', () async {
        await execute(AndroidTestLayout.selfInstrumenting);

        expect(
          runs.map((run) => run.last),
          contains(endsWith('android_test_util/orchestrator-1.5.1.apk')),
        );
      });

      test('passes clearPackageData only to in-app tests', () async {
        expect(
          await execute(AndroidTestLayout.inApp),
          contains('-e clearPackageData true'),
        );
        expect(
          await execute(AndroidTestLayout.selfInstrumenting),
          isNot(contains('clearPackageData')),
        );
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
            '--debug',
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
            '--debug',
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
            '--debug',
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
            '--debug',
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

    group('isPrebuiltAndroidTestApk', () {
      test('recognizes in-app and self-instrumenting test APK names', () {
        expect(
          AndroidTestBackend.isPrebuiltAndroidTestApk(
            'build/app-debug-androidTest.apk',
          ),
          isTrue,
        );
        expect(
          AndroidTestBackend.isPrebuiltAndroidTestApk(
            'build/patrolTest-debug.apk',
          ),
          isTrue,
        );
        expect(
          AndroidTestBackend.isPrebuiltAndroidTestApk(
            r'C:\out\patrolTest-dev-debug.apk',
          ),
          isTrue,
        );
        expect(
          AndroidTestBackend.isPrebuiltAndroidTestApk('build/app-debug.apk'),
          isFalse,
        );
      });
    });

    group('installPrebuiltApks', () {
      setUp(() {
        when(
          () => processManager.run(any(), runInShell: any(named: 'runInShell')),
        ).thenAnswer((_) async => ProcessResult(0, 0, '', ''));
      });

      test('accepts patrolTest-*.apk as the instrumentation APK', () async {
        final dir = fs.directory('/apks')..createSync(recursive: true);
        dir.childFile('app-debug.apk').writeAsStringSync('app');
        dir.childFile('patrolTest-debug.apk').writeAsStringSync('test');

        await androidTestBackend.installPrebuiltApks(
          apksDir: '/apks',
          device: androidDevice,
        );

        verify(
          () => processManager.run([
            'adb',
            '-s',
            androidDeviceId,
            'install',
            '-r',
            '-t',
            '/apks/app-debug.apk',
          ], runInShell: true),
        ).called(1);
        verify(
          () => processManager.run([
            'adb',
            '-s',
            androidDeviceId,
            'install',
            '-r',
            '-t',
            '/apks/patrolTest-debug.apk',
          ], runInShell: true),
        ).called(1);
      });
    });
  });
}
