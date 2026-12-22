import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/android/android_test_layout.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/commands/develop_options.dart';
import 'package:patrol_cli/src/commands/develop_service.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/crossplatform/video_recording_config.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart' show BuildMode;
import 'package:patrol_cli/src/pubspec_reader.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:patrol_log/patrol_log.dart';
import 'package:test/test.dart';

import '../src/mocks.dart';

void main() {
  group('DevelopService', () {
    late MockDeviceFinder deviceFinder;
    late MockTestFinderFactory testFinderFactory;
    late MockTestFinder testFinder;
    late MockTestBundler testBundler;
    late MockDartDefinesReader dartDefinesReader;
    late MockCompatibilityChecker compatibilityChecker;
    late MockPubspecReader pubspecReader;
    late MockAndroidTestBackend androidTestBackend;
    late MockIOSTestBackend iosTestBackend;
    late MockMacOSTestBackend macosTestBackend;
    late MockWebTestBackend webTestBackend;
    late MockLinuxTestBackend linuxTestBackend;
    late MockFlutterTool flutterTool;
    late MockLogger logger;

    const androidDevice = Device(
      name: 'emulator-5554',
      id: 'emulator-5554',
      targetPlatform: TargetPlatform.android,
      real: false,
    );

    const iosDevice = Device(
      name: 'iPhone 17 Pro',
      id: 'iphone-17-pro',
      targetPlatform: TargetPlatform.iOS,
      real: true,
    );

    const iosSimulator = Device(
      name: 'iPhone 17 Pro',
      id: 'iphone-17-pro-simulator',
      targetPlatform: TargetPlatform.iOS,
      real: false,
    );

    setUpAll(() {
      registerFallbackValue(
        const AndroidAppOptions(
          flutter: FlutterAppOptions(
            command: FlutterCommand('flutter'),
            target: 'patrol_test/test_bundle.dart',
            flavor: null,
            buildMode: BuildMode.debug,
            dartDefines: <String, String>{},
            dartDefineFromFilePaths: <String>[],
            buildName: null,
            buildNumber: null,
          ),
          packageName: 'com.example.app',
          appServerPort: 8080,
          testServerPort: 8081,
          uninstall: false,
          testLayout: AndroidTestLayout.selfInstrumenting,
        ),
      );
      registerFallbackValue(
        IOSAppOptions(
          flutter: const FlutterAppOptions(
            command: FlutterCommand('flutter'),
            target: 'patrol_test/test_bundle.dart',
            flavor: null,
            buildMode: BuildMode.debug,
            dartDefines: <String, String>{},
            dartDefineFromFilePaths: <String>[],
            buildName: null,
            buildNumber: null,
          ),
          bundleId: 'com.example.app',
          scheme: 'Runner',
          configuration: 'Debug',
          simulator: true,
          osVersion: 'latest',
          appServerPort: 8080,
          testServerPort: 8081,
        ),
      );
      registerFallbackValue(androidDevice);
      registerFallbackValue(const FlutterCommand('flutter'));
      registerFallbackValue(<String, String>{});
    });

    setUp(() {
      deviceFinder = MockDeviceFinder();
      testFinderFactory = MockTestFinderFactory();
      testFinder = MockTestFinder();
      testBundler = MockTestBundler();
      dartDefinesReader = MockDartDefinesReader();
      compatibilityChecker = MockCompatibilityChecker();
      pubspecReader = MockPubspecReader();
      androidTestBackend = MockAndroidTestBackend();
      when(
        () => androidTestBackend.detectTestLayout(),
      ).thenReturn(AndroidTestLayout.selfInstrumenting);
      iosTestBackend = MockIOSTestBackend();
      macosTestBackend = MockMacOSTestBackend();
      webTestBackend = MockWebTestBackend();
      linuxTestBackend = MockLinuxTestBackend();
      flutterTool = MockFlutterTool();
      logger = MockLogger();

      when(() => logger.detail(any())).thenReturn(null);
      when(() => logger.info(any())).thenReturn(null);
      when(() => logger.err(any())).thenReturn(null);

      when(
        pubspecReader.read,
      ).thenReturn(PatrolPubspecConfig.empty(flutterPackageName: 'test_app'));

      when(() => testFinderFactory.create(any())).thenReturn(testFinder);
      when(
        () => testFinder.findTest(any(), any()),
      ).thenReturn('patrol_test/onboarding_test.dart');

      when(() => testBundler.ensureEntrypoint(any())).thenReturn(null);
      when(
        () => testBundler.getEntrypointFile(any()),
      ).thenReturn(MemoryFileSystem().file('patrol_test/test_bundle.dart'));
      when(() => testBundler.deleteEntrypointProxy(any())).thenReturn(null);

      when(() => dartDefinesReader.fromFile()).thenReturn(<String, String>{});
      when(
        () => dartDefinesReader.fromCli(args: any(named: 'args')),
      ).thenReturn(<String, String>{});
      when(
        () => dartDefinesReader.extractDartDefineConfigJsonMap(any()),
      ).thenReturn(<String, Object?>{});

      when(
        () => deviceFinder.find(
          any(),
          flutterCommand: any(named: 'flutterCommand'),
        ),
      ).thenAnswer((_) async => [androidDevice]);

      when(() => androidTestBackend.build(any())).thenAnswer((_) async {});
      when(androidTestBackend.startAdbServer).thenAnswer((_) async {});
    });

    DevelopService buildService({void Function(Entry entry)? onLogEntry}) =>
        DevelopService(
          deviceFinder: deviceFinder,
          testFinderFactory: testFinderFactory,
          testBundler: testBundler,
          dartDefinesReader: dartDefinesReader,
          compatibilityChecker: compatibilityChecker,
          pubspecReader: pubspecReader,
          androidTestBackend: androidTestBackend,
          iosTestBackend: iosTestBackend,
          macosTestBackend: macosTestBackend,
          webTestBackend: webTestBackend,
          linuxTestBackend: linuxTestBackend,
          flutterTool: flutterTool,
          logger: logger,
          stdin: const Stream.empty(),
          onTestsCompleted: (result) => _lastResult = result,
          onLogEntry: onLogEntry,
        );

    const options = DevelopOptions(
      target: 'onboarding_test.dart',
      flutterCommand: FlutterCommand('flutter'),
      buildMode: BuildMode.debug,
      testServerPort: 8081,
      appServerPort: 8080,
      generateBundle: false,
      uninstall: false,
      checkCompatibility: false,
    );

    test(
      'reports test completion when the app shuts down before attach returns',
      () async {
        // The backend process exits early (e.g. "App shut down on request")
        // while `flutter attach` stays alive for the whole session.
        final backendExit = Completer<void>();
        when(
          () => androidTestBackend.execute(
            any(),
            any(),
            interruptible: any(named: 'interruptible'),
            showFlutterLogs: any(named: 'showFlutterLogs'),
            hideTestSteps: any(named: 'hideTestSteps'),
            flavor: any(named: 'flavor'),
            clearTestSteps: any(named: 'clearTestSteps'),
            onLogEntry: any(named: 'onLogEntry'),
          ),
        ).thenAnswer((_) => backendExit.future);

        // attach never completes -- it blocks for the whole develop session.
        final attachNeverCompletes = Completer<void>();
        when(
          () => flutterTool.attachForHotRestart(
            flutterCommand: any(named: 'flutterCommand'),
            deviceId: any(named: 'deviceId'),
            target: any(named: 'target'),
            appId: any(named: 'appId'),
            dartDefines: any(named: 'dartDefines'),
            openDevtools: any(named: 'openDevtools'),
            attachUsingUrl: any(named: 'attachUsingUrl'),
            debugUrl: any(named: 'debugUrl'),
            forwardFlutterLogs: any(named: 'forwardFlutterLogs'),
            removeAdbForwards: any(named: 'removeAdbForwards'),
            onQuit: any(named: 'onQuit'),
          ),
        ).thenAnswer((_) => attachNeverCompletes.future);

        _lastResult = null;

        // `run()` never returns (attach is still pending), so don't await it.
        unawaited(buildService().run(options));

        // Simulate the app shutting down after the test started.
        await Future<void>.delayed(const Duration(milliseconds: 10));
        backendExit.complete();

        // onTestsCompleted must fire promptly -- BEFORE attach returns.
        // Before the fix this only happened after attach, so it never fired
        // and MCP callers hung until their global timeout.
        await _waitFor(() => _lastResult != null);

        expect(_lastResult, isNotNull);
        expect(_lastResult!.success, isTrue);
        expect(attachNeverCompletes.isCompleted, isFalse);
      },
    );

    test(
      'reports failure when the backend fails before attach returns',
      () async {
        final backendExit = Completer<void>();
        when(
          () => androidTestBackend.execute(
            any(),
            any(),
            interruptible: any(named: 'interruptible'),
            showFlutterLogs: any(named: 'showFlutterLogs'),
            hideTestSteps: any(named: 'hideTestSteps'),
            flavor: any(named: 'flavor'),
            clearTestSteps: any(named: 'clearTestSteps'),
            onLogEntry: any(named: 'onLogEntry'),
          ),
        ).thenAnswer((_) => backendExit.future);

        final attachNeverCompletes = Completer<void>();
        when(
          () => flutterTool.attachForHotRestart(
            flutterCommand: any(named: 'flutterCommand'),
            deviceId: any(named: 'deviceId'),
            target: any(named: 'target'),
            appId: any(named: 'appId'),
            dartDefines: any(named: 'dartDefines'),
            openDevtools: any(named: 'openDevtools'),
            attachUsingUrl: any(named: 'attachUsingUrl'),
            debugUrl: any(named: 'debugUrl'),
            forwardFlutterLogs: any(named: 'forwardFlutterLogs'),
            removeAdbForwards: any(named: 'removeAdbForwards'),
            onQuit: any(named: 'onQuit'),
          ),
        ).thenAnswer((_) => attachNeverCompletes.future);

        _lastResult = null;

        // The failure is rethrown by run(); swallow it here since the
        // assertion is on the reported result, not on run()'s error.
        buildService().run(options).ignore();

        await Future<void>.delayed(const Duration(milliseconds: 10));
        backendExit.completeError(Exception('boom'));

        await _waitFor(() => _lastResult != null);

        expect(_lastResult, isNotNull);
        expect(_lastResult!.success, isFalse);
        expect(_lastResult!.error, isA<Exception>());
      },
    );

    test('uses runtime discovery by default', () async {
      final built = Completer<AndroidAppOptions>();
      when(() => androidTestBackend.build(any())).thenAnswer((
        invocation,
      ) async {
        built.complete(
          invocation.positionalArguments.first as AndroidAppOptions,
        );
      });

      buildService().run(options).ignore();

      expect((await built.future).emitTestManifest, isFalse);
    });

    /// Makes the pubspec report `patrol.emit_test_manifest: true`.
    void enableManifestInPubspec() {
      when(pubspecReader.read).thenReturn(
        PatrolPubspecConfig.empty(flutterPackageName: 'test_app')
          ..emitTestManifest = true,
      );
    }

    test(
      'passes emit_test_manifest from pubspec to the Android build',
      () async {
        enableManifestInPubspec();

        final built = Completer<AndroidAppOptions>();
        when(() => androidTestBackend.build(any())).thenAnswer((
          invocation,
        ) async {
          built.complete(
            invocation.positionalArguments.first as AndroidAppOptions,
          );
        });

        buildService().run(options).ignore();

        expect((await built.future).emitTestManifest, isTrue);
      },
    );

    test('passes emit_test_manifest from pubspec to the iOS build', () async {
      enableManifestInPubspec();

      const iosDevice = Device(
        name: 'iPhone 15',
        id: 'iphone-15',
        targetPlatform: TargetPlatform.iOS,
        real: false,
      );
      when(
        () => deviceFinder.find(
          any(),
          flutterCommand: any(named: 'flutterCommand'),
        ),
      ).thenAnswer((_) async => [iosDevice]);
      when(
        () => iosTestBackend.getInstalledAppsEnvVariable(any()),
      ).thenAnswer((_) async => '');

      final built = Completer<IOSAppOptions>();
      when(() => iosTestBackend.build(any())).thenAnswer((invocation) async {
        built.complete(invocation.positionalArguments.first as IOSAppOptions);
      });

      buildService().run(options).ignore();

      expect((await built.future).emitTestManifest, isTrue);
    });

    for (final (real, simulatorId) in [(false, 'UDID'), (true, null)]) {
      test('builds iOS with simulatorId $simulatorId when the device is '
          '${real ? 'physical' : 'a simulator'}', () async {
        when(
          () => deviceFinder.find(
            any(),
            flutterCommand: any(named: 'flutterCommand'),
          ),
        ).thenAnswer(
          (_) async => [
            Device(
              name: 'iPhone 15',
              id: 'UDID',
              targetPlatform: TargetPlatform.iOS,
              real: real,
            ),
          ],
        );
        when(
          () => iosTestBackend.getInstalledAppsEnvVariable(any()),
        ).thenAnswer((_) async => '');

        final built = Completer<IOSAppOptions>();
        when(() => iosTestBackend.build(any())).thenAnswer((invocation) async {
          built.complete(invocation.positionalArguments.first as IOSAppOptions);
        });

        buildService().run(options).ignore();

        expect((await built.future).simulatorId, simulatorId);
      });
    }

    test('--no-emit-test-manifest overrides the pubspec value', () async {
      enableManifestInPubspec();

      final built = Completer<AndroidAppOptions>();
      when(() => androidTestBackend.build(any())).thenAnswer((
        invocation,
      ) async {
        built.complete(
          invocation.positionalArguments.first as AndroidAppOptions,
        );
      });

      buildService()
          .run(
            const DevelopOptions(
              target: 'onboarding_test.dart',
              flutterCommand: FlutterCommand('flutter'),
              buildMode: BuildMode.debug,
              testServerPort: 8081,
              appServerPort: 8080,
              generateBundle: false,
              uninstall: false,
              checkCompatibility: false,
              emitTestManifest: false,
            ),
          )
          .ignore();

      expect((await built.future).emitTestManifest, isFalse);
    });

    test('hotRestartReady fails with why flutter attach exited', () async {
      when(
        () => webTestBackend.hotRestartReady,
      ).thenAnswer((_) => Completer<void>().future);
      when(
        () => flutterTool.hotRestartReady,
      ).thenAnswer((_) => Completer<void>().future);
      when(() => flutterTool.attachFailed).thenAnswer(
        (_) async =>
            'Hot Restart is not available: `flutter attach` exited '
            'with code 64',
      );

      await expectLater(
        buildService().hotRestartReady,
        throwsA(
          isA<ToolExit>().having(
            (e) => e.message,
            'message',
            contains('exited with code 64'),
          ),
        ),
      );
    });

    test('hotRestartReady completes once flutter attach is ready', () async {
      when(
        () => webTestBackend.hotRestartReady,
      ).thenAnswer((_) => Completer<void>().future);
      when(() => flutterTool.hotRestartReady).thenAnswer((_) async {});
      when(
        () => flutterTool.attachFailed,
      ).thenAnswer((_) => Completer<String>().future);

      await expectLater(buildService().hotRestartReady, completes);
    });

    test('hotRestartReady fails at once when flutter attach died after '
        'attaching', () async {
      when(
        () => webTestBackend.hotRestartReady,
      ).thenAnswer((_) => Completer<void>().future);
      when(
        () => flutterTool.hotRestartReady,
      ).thenAnswer((_) => Future<void>.value());
      when(() => flutterTool.attachFailure).thenReturn(
        'Hot Restart is not available: `flutter attach` exited with code 1',
      );
      when(
        () => flutterTool.attachFailed,
      ).thenAnswer((_) => Completer<String>().future);

      await expectLater(
        buildService().hotRestartReady,
        throwsA(
          isA<ToolExit>().having(
            (e) => e.message,
            'message',
            contains('exited with code 1'),
          ),
        ),
      );
    });

    group('on Linux', () {
      const linuxDevice = Device(
        name: 'Linux',
        id: 'linux',
        targetPlatform: TargetPlatform.linux,
        real: true,
      );

      setUpAll(() {
        registerFallbackValue(
          const LinuxAppOptions(
            flutter: FlutterAppOptions(
              command: FlutterCommand('flutter'),
              target: 'patrol_test/test_bundle.dart',
              flavor: null,
              buildMode: BuildMode.debug,
              dartDefines: <String, String>{},
              dartDefineFromFilePaths: <String>[],
              buildName: null,
              buildNumber: null,
            ),
            appServerPort: 8080,
          ),
        );
        registerFallbackValue(MockFlutterTool());
        registerFallbackValue(const Stream<List<int>>.empty());
      });

      setUp(() {
        when(
          () => deviceFinder.find(
            any(),
            flutterCommand: any(named: 'flutterCommand'),
          ),
        ).thenAnswer((_) async => [linuxDevice]);
      });

      test('runs the app with the Linux backend and never calls flutter '
          'attach', () async {
        LinuxAppOptions? developOptions;
        when(
          () => linuxTestBackend.develop(
            any(),
            any(),
            any(),
            stdin: any(named: 'stdin'),
            showFlutterLogs: any(named: 'showFlutterLogs'),
            hideTestSteps: any(named: 'hideTestSteps'),
            clearTestSteps: any(named: 'clearTestSteps'),
            onLogEntry: any(named: 'onLogEntry'),
          ),
        ).thenAnswer((invocation) async {
          developOptions = invocation.positionalArguments[1] as LinuxAppOptions;
        });

        _lastResult = null;
        // Completes on its own: nothing waits for `flutter attach`.
        await buildService().run(
          const DevelopOptions(
            target: 'onboarding_test.dart',
            flutterCommand: FlutterCommand('flutter'),
            buildMode: BuildMode.debug,
            flavor: 'staging',
            testServerPort: 8081,
            appServerPort: 8080,
            generateBundle: false,
            uninstall: false,
            checkCompatibility: false,
          ),
        );

        expect(_lastResult?.success, isTrue);
        expect(developOptions?.flutter.flavor, 'staging');
        expect(
          developOptions?.flutter.dartDefines['PATROL_HOT_RESTART'],
          'true',
        );
        verifyNever(
          () => flutterTool.attachForHotRestart(
            flutterCommand: any(named: 'flutterCommand'),
            deviceId: any(named: 'deviceId'),
            target: any(named: 'target'),
            appId: any(named: 'appId'),
            dartDefines: any(named: 'dartDefines'),
            openDevtools: any(named: 'openDevtools'),
            attachUsingUrl: any(named: 'attachUsingUrl'),
            debugUrl: any(named: 'debugUrl'),
            forwardFlutterLogs: any(named: 'forwardFlutterLogs'),
            onQuit: any(named: 'onQuit'),
          ),
        );
      });
    });

    group('with prebuilt APKs', () {
      const prebuiltOptions = DevelopOptions(
        target: 'onboarding_test.dart',
        flutterCommand: FlutterCommand('flutter'),
        buildMode: BuildMode.debug,
        testServerPort: 8081,
        appServerPort: 8080,
        generateBundle: false,
        uninstall: false,
        checkCompatibility: false,
        prebuiltApksDir: '/apks',
        videoConfig: VideoRecordingConfig(
          enabled: true,
          outputDirectory: 'videos',
        ),
      );

      late Completer<void> attachCompleter;
      late Completer<void> backendExit;
      bool Function()? backendAcceptLogEntries;
      var backendStarted = false;
      var hotRestarts = 0;

      setUpAll(() {
        registerFallbackValue(
          const FlutterAppOptions(
            command: FlutterCommand('flutter'),
            target: 'patrol_test/test_bundle.dart',
            flavor: null,
            buildMode: BuildMode.debug,
            dartDefines: <String, String>{},
            dartDefineFromFilePaths: <String>[],
            buildName: null,
            buildNumber: null,
          ),
        );
      });

      setUp(() {
        attachCompleter = Completer<void>();
        backendExit = Completer<void>();
        backendAcceptLogEntries = null;
        backendStarted = false;
        hotRestarts = 0;

        when(
          () => androidTestBackend.prepareSourcesForAttach(any()),
        ).thenAnswer((_) async {});
        when(
          () => androidTestBackend.installPrebuiltApks(
            apksDir: any(named: 'apksDir'),
            device: any(named: 'device'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => androidTestBackend.executePrebuilt(
            any(),
            any(),
            showFlutterLogs: any(named: 'showFlutterLogs'),
            hideTestSteps: any(named: 'hideTestSteps'),
            clearTestSteps: any(named: 'clearTestSteps'),
            onLogEntry: any(named: 'onLogEntry'),
            videoConfig: any(named: 'videoConfig'),
            acceptLogEntries: any(named: 'acceptLogEntries'),
          ),
        ).thenAnswer((invocation) {
          backendAcceptLogEntries =
              invocation.namedArguments[#acceptLogEntries] as bool Function()?;
          backendStarted = true;
          return backendExit.future;
        });
        when(
          () => flutterTool.attachForHotRestart(
            flutterCommand: any(named: 'flutterCommand'),
            deviceId: any(named: 'deviceId'),
            target: any(named: 'target'),
            appId: any(named: 'appId'),
            dartDefines: any(named: 'dartDefines'),
            openDevtools: any(named: 'openDevtools'),
            attachUsingUrl: any(named: 'attachUsingUrl'),
            forwardFlutterLogs: any(named: 'forwardFlutterLogs'),
            removeAdbForwards: any(named: 'removeAdbForwards'),
            onQuit: any(named: 'onQuit'),
          ),
        ).thenAnswer((_) => attachCompleter.future);
        when(
          () => flutterTool.hotRestart(
            onCompleted: any(named: 'onCompleted'),
            onFailed: any(named: 'onFailed'),
          ),
        ).thenAnswer((invocation) {
          hotRestarts++;
          // The real FlutterTool fires this once `flutter attach` reports
          // 'Restarted application ...'.
          (invocation.namedArguments[#onCompleted] as void Function()?)?.call();
        });
      });

      test(
        'skips the build, prepares the sources and hot restarts once attached',
        () async {
          unawaited(buildService().run(prebuiltOptions));
          await _waitFor(() => backendStarted);

          verifyNever(() => androidTestBackend.build(any()));
          verify(
            () => androidTestBackend.prepareSourcesForAttach(any()),
          ).called(1);
          final apksDir = verify(
            () => androidTestBackend.installPrebuiltApks(
              apksDir: captureAny(named: 'apksDir'),
              device: any(named: 'device'),
            ),
          ).captured.single;
          expect(apksDir, '/apks');
          final videoConfig =
              verify(
                    () => androidTestBackend.executePrebuilt(
                      any(),
                      any(),
                      showFlutterLogs: any(named: 'showFlutterLogs'),
                      hideTestSteps: any(named: 'hideTestSteps'),
                      clearTestSteps: any(named: 'clearTestSteps'),
                      onLogEntry: any(named: 'onLogEntry'),
                      videoConfig: captureAny(named: 'videoConfig'),
                      acceptLogEntries: any(named: 'acceptLogEntries'),
                    ),
                  ).captured.single
                  as VideoRecordingConfig?;
          // --record-video must keep working with prebuilt APKs.
          expect(videoConfig, same(prebuiltOptions.videoConfig));

          // The APK runs the test bundled at build time; the requested target
          // is only hot restarted in once `flutter attach` has connected.
          expect(hotRestarts, 0);
          attachCompleter.complete();
          await _waitFor(() => hotRestarts == 1);
        },
      );

      test('opens the log-entry gate only once the requested target is hot '
          'restarted', () async {
        unawaited(buildService(onLogEntry: (_) {}).run(prebuiltOptions));
        await _waitFor(() => backendAcceptLogEntries != null);

        // While the gate is closed the backend drops entries (see
        // AndroidTestBackend.composeLogEntryCallback), so nothing the
        // placeholder test emits reaches the caller or starts a recording.
        expect(backendAcceptLogEntries!(), isFalse);

        attachCompleter.complete();
        await _waitFor(() => hotRestarts == 1);

        expect(backendAcceptLogEntries!(), isTrue);
      });

      test(
        'fails instead of hanging when the instrumentation exits early',
        () async {
          // The backend settles immediately (e.g. `am instrument` printed an
          // error and returned) while attach never connects. Previously the
          // CLI would sit on `flutter attach` forever.
          backendExit.complete();

          await expectLater(
            buildService().run(prebuiltOptions),
            throwsA(isA<ToolExit>()),
          );
          verifyNever(
            () => flutterTool.hotRestart(
              onCompleted: any(named: 'onCompleted'),
              onFailed: any(named: 'onFailed'),
            ),
          );
        },
      );

      test("fails with attach's exit code when attach dies first", () async {
        const stderrLine = 'Could not find an option named "--flavor".';
        when(() => flutterTool.attachExitCode).thenReturn(64);
        when(() => flutterTool.attachFailure).thenReturn(
          'Hot Restart is not available: `flutter attach` exited with code '
          '64:\n\t$stderrLine',
        );
        attachCompleter.complete();

        await expectLater(
          buildService().run(prebuiltOptions),
          throwsA(
            isA<ToolExit>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('exited with code 64'),
                contains('requested target'),
                isNot(contains(stderrLine)),
              ),
            ),
          ),
        );
        verifyNever(() => logger.err(any(that: contains('please report it'))));
        verifyNever(
          () => flutterTool.hotRestart(
            onCompleted: any(named: 'onCompleted'),
            onFailed: any(named: 'onFailed'),
          ),
        );
      });

      test('is rejected on non-Android devices', () async {
        const iosDevice = Device(
          name: 'iPhone',
          id: 'ios-sim',
          targetPlatform: TargetPlatform.iOS,
          real: false,
        );
        when(
          () => deviceFinder.find(
            any(),
            flutterCommand: any(named: 'flutterCommand'),
          ),
        ).thenAnswer((_) async => [iosDevice]);

        await expectLater(
          buildService().run(prebuiltOptions),
          throwsA(isA<ToolExit>()),
        );
        verifyNever(() => androidTestBackend.build(any()));
      });
    });

    group('restartInto', () {
      const bundlingOptions = DevelopOptions(
        target: 'onboarding_test.dart',
        flutterCommand: FlutterCommand('flutter'),
        buildMode: BuildMode.debug,
        testServerPort: 8081,
        appServerPort: 8080,
        uninstall: false,
        checkCompatibility: false,
      );

      late File bundle;
      void Function(Entry entry)? backendOnLogEntry;
      void Function()? restartCompleted;
      void Function(String compilerOutput)? restartFailed;

      setUp(() {
        bundle = MemoryFileSystem().file('patrol_test/test_bundle.dart')
          ..createSync(recursive: true);
        backendOnLogEntry = null;
        restartCompleted = null;
        restartFailed = null;

        when(
          () => testFinder.findTest('b_test.dart', any()),
        ).thenReturn('patrol_test/b_test.dart');
        when(() => testBundler.getBundledTestFile(any())).thenReturn(bundle);
        when(
          () => testBundler.createDevelopTestBundle(any(), any()),
        ).thenAnswer((invocation) {
          bundle.writeAsStringSync(
            'bundle of ${invocation.positionalArguments[1]}',
          );
        });
        when(
          () => androidTestBackend.execute(
            any(),
            any(),
            interruptible: any(named: 'interruptible'),
            showFlutterLogs: any(named: 'showFlutterLogs'),
            hideTestSteps: any(named: 'hideTestSteps'),
            flavor: any(named: 'flavor'),
            clearTestSteps: any(named: 'clearTestSteps'),
            onLogEntry: any(named: 'onLogEntry'),
          ),
        ).thenAnswer((invocation) {
          backendOnLogEntry =
              invocation.namedArguments[#onLogEntry]
                  as void Function(Entry entry)?;
          return Completer<void>().future;
        });
        when(
          () => flutterTool.attachForHotRestart(
            flutterCommand: any(named: 'flutterCommand'),
            deviceId: any(named: 'deviceId'),
            target: any(named: 'target'),
            appId: any(named: 'appId'),
            dartDefines: any(named: 'dartDefines'),
            openDevtools: any(named: 'openDevtools'),
            attachUsingUrl: any(named: 'attachUsingUrl'),
            debugUrl: any(named: 'debugUrl'),
            forwardFlutterLogs: any(named: 'forwardFlutterLogs'),
            removeAdbForwards: any(named: 'removeAdbForwards'),
            onQuit: any(named: 'onQuit'),
          ),
        ).thenAnswer((_) => Completer<void>().future);
        when(
          () => flutterTool.hotRestart(
            onCompleted: any(named: 'onCompleted'),
            onFailed: any(named: 'onFailed'),
          ),
        ).thenAnswer((invocation) {
          restartCompleted =
              invocation.namedArguments[#onCompleted] as void Function()?;
          restartFailed =
              invocation.namedArguments[#onFailed]
                  as void Function(String compilerOutput)?;
        });
      });

      Future<DevelopService> startSession({
        DevelopOptions options = bundlingOptions,
        void Function(Entry entry)? onLogEntry,
      }) async {
        final service = buildService(onLogEntry: onLogEntry ?? (_) {});
        unawaited(service.run(options));
        await _waitFor(() => backendOnLogEntry != null);
        return service;
      }

      test('rewrites the bundle and hot restarts into the new test', () async {
        final service = await startSession();
        expect(bundle.readAsStringSync(), contains('onboarding_test.dart'));

        final switched = service.restartInto('b_test.dart');
        await _waitFor(() => restartCompleted != null);
        expect(bundle.readAsStringSync(), 'bundle of patrol_test/b_test.dart');

        restartCompleted!();
        expect(await switched, isNull);
      });

      test(
        'drops log entries until the restart into the new test completes',
        () async {
          final received = <Entry>[];
          final service = await startSession(onLogEntry: received.add);
          final entry = LogEntry(message: 'from the replaced test');

          final switched = service.restartInto('b_test.dart');
          await _waitFor(() => restartCompleted != null);
          backendOnLogEntry!(entry);
          expect(received, isEmpty);

          restartCompleted!();
          await switched;
          backendOnLogEntry!(entry);
          expect(received, [entry]);
        },
      );

      test('restores the previous bundle and returns the compiler output when '
          'the restart is rejected', () async {
        final service = await startSession();
        final previous = bundle.readAsStringSync();

        final switched = service.restartInto('b_test.dart');
        await _waitFor(() => restartFailed != null);
        restartFailed!("b_test.dart:3:1: Error: Expected ';' after this.");

        final failure = await switched;
        expect(
          failure?.message,
          "b_test.dart:3:1: Error: Expected ';' after this.",
        );
        expect(failure?.kind, RestartFailureKind.rejected);
        expect(bundle.readAsStringSync(), previous);
      });

      test('keeps a switch that outlives its wait in flight until it '
          'finishes', () async {
        final received = <Entry>[];
        final service = await startSession(onLogEntry: received.add);
        final entry = LogEntry(message: 'from the replaced test');

        final failure = await service.restartInto(
          'b_test.dart',
          timeout: const Duration(milliseconds: 50),
        );
        expect(failure?.kind, RestartFailureKind.timedOut);
        expect(
          (await service.restartInto('c_test.dart'))?.kind,
          RestartFailureKind.busy,
        );
        backendOnLogEntry!(entry);
        expect(received, isEmpty);

        restartCompleted!();
        expect(await failure!.settled, isNull);
        expect(bundle.readAsStringSync(), 'bundle of patrol_test/b_test.dart');
        backendOnLogEntry!(entry);
        expect(received, [entry]);
      });

      test('restores the previous bundle when a switch that outlived its wait '
          'is rejected', () async {
        final service = await startSession();
        final previous = bundle.readAsStringSync();

        final failure = await service.restartInto(
          'b_test.dart',
          timeout: const Duration(milliseconds: 50),
        );
        restartFailed!("b_test.dart:3:1: Error: Expected ';' after this.");

        final late = await failure!.settled;
        expect(late?.kind, RestartFailureKind.rejected);
        expect(bundle.readAsStringSync(), previous);
      });

      test('restartCurrent returns the compiler output of a rejected restart '
          'and keeps the bundle', () async {
        final service = await startSession();
        final previous = bundle.readAsStringSync();

        final restarted = service.restartCurrent();
        await _waitFor(() => restartFailed != null);
        restartFailed!("a_test.dart:3:1: Error: Expected ';' after this.");

        final failure = await restarted;
        expect(
          failure?.message,
          "a_test.dart:3:1: Error: Expected ';' after this.",
        );
        expect(failure?.kind, RestartFailureKind.rejected);
        expect(bundle.readAsStringSync(), previous);
      });

      test('restartCurrent reports a restart that outlives its wait as timed '
          'out', () async {
        final service = await startSession();

        final failure = await service.restartCurrent(
          timeout: const Duration(milliseconds: 50),
        );

        expect(failure?.kind, RestartFailureKind.timedOut);
      });

      test('restartCurrent returns null once the restart completes', () async {
        final service = await startSession();

        final restarted = service.restartCurrent();
        await _waitFor(() => restartCompleted != null);
        restartCompleted!();

        expect(await restarted, isNull);
      });

      test('replaces flutter attach when the dart-defines change', () async {
        Map<String, String>? reattachedWith;
        void Function()? reattachCompleted;
        when(
          () => flutterTool.reattach(
            dartDefines: any(named: 'dartDefines'),
            onCompleted: any(named: 'onCompleted'),
            onFailed: any(named: 'onFailed'),
          ),
        ).thenAnswer((invocation) async {
          reattachedWith =
              invocation.namedArguments[#dartDefines] as Map<String, String>;
          reattachCompleted =
              invocation.namedArguments[#onCompleted] as void Function()?;
        });
        final service = await startSession();

        final switched = service.restartInto(
          'b_test.dart',
          dartDefines: {'API_URL': 'https://staging.example.com'},
        );
        await _waitFor(() => reattachCompleted != null);
        reattachCompleted!();

        expect(await switched, isNull);
        expect(
          reattachedWith,
          containsPair('API_URL', 'https://staging.example.com'),
        );
        expect(reattachedWith, containsPair('PATROL_HOT_RESTART', 'true'));
        expect(restartCompleted, isNull, reason: 'no plain hot restart');
        expect(
          service.changesDartDefines({
            'API_URL': 'https://staging.example.com',
          }),
          isFalse,
        );
      });

      test('keeps the new dart-defines when the restart through the replaced '
          'flutter attach fails', () async {
        void Function(String compilerOutput)? reattachFailed;
        when(
          () => flutterTool.reattach(
            dartDefines: any(named: 'dartDefines'),
            onCompleted: any(named: 'onCompleted'),
            onFailed: any(named: 'onFailed'),
          ),
        ).thenAnswer((invocation) async {
          reattachFailed =
              invocation.namedArguments[#onFailed]
                  as void Function(String compilerOutput)?;
        });
        final service = await startSession();

        final switched = service.restartInto(
          'b_test.dart',
          dartDefines: {'API_URL': 'two'},
        );
        await _waitFor(() => reattachFailed != null);
        reattachFailed!("b_test.dart:3:1: Error: Expected ';' after this.");

        expect((await switched)?.message, contains('Error'));
        expect(service.changesDartDefines({'API_URL': 'two'}), isFalse);
      });

      test('refuses a switch while another one is still running', () async {
        final service = await startSession();

        final first = service.restartInto('b_test.dart');
        await _waitFor(() => restartCompleted != null);
        final busy = await service.restartInto('b_test.dart');
        expect(busy?.message, contains('still running'));
        expect(busy?.kind, RestartFailureKind.busy);

        restartCompleted!();
        expect(await first, isNull);
      });

      test('switches a web session through the web backend', () async {
        registerFallbackValue(
          const WebAppOptions(
            flutter: FlutterAppOptions(
              command: FlutterCommand('flutter'),
              target: 'patrol_test/test_bundle.dart',
              flavor: null,
              buildMode: BuildMode.debug,
              dartDefines: <String, String>{},
              dartDefineFromFilePaths: <String>[],
              buildName: null,
              buildNumber: null,
            ),
          ),
        );
        registerFallbackValue(MockFlutterTool());
        registerFallbackValue(const Stream<List<int>>.empty());
        void Function()? webRestartCompleted;
        when(
          () => deviceFinder.find(
            any(),
            flutterCommand: any(named: 'flutterCommand'),
          ),
        ).thenAnswer(
          (_) async => [
            const Device(
              name: 'Chrome',
              id: 'chrome',
              targetPlatform: TargetPlatform.web,
              real: false,
            ),
          ],
        );
        when(
          () => webTestBackend.buildForDevelop(any()),
        ).thenAnswer((_) async {});
        when(
          () => webTestBackend.develop(
            any(),
            any(),
            any(),
            showFlutterLogs: any(named: 'showFlutterLogs'),
            hideTestSteps: any(named: 'hideTestSteps'),
            clearTestSteps: any(named: 'clearTestSteps'),
            stdin: any(named: 'stdin'),
            onLogEntry: any(named: 'onLogEntry'),
            openDevtools: any(named: 'openDevtools'),
          ),
        ).thenAnswer((invocation) {
          backendOnLogEntry =
              invocation.namedArguments[#onLogEntry]
                  as void Function(Entry entry)?;
          return Completer<void>().future;
        });
        when(
          () => webTestBackend.hotRestart(
            any(),
            onCompleted: any(named: 'onCompleted'),
            onFailed: any(named: 'onFailed'),
          ),
        ).thenAnswer((invocation) async {
          webRestartCompleted =
              invocation.namedArguments[#onCompleted] as void Function()?;
        });
        // A Flutter that cannot report its version passes the web version check.
        final service = await startSession(
          options: const DevelopOptions(
            target: 'onboarding_test.dart',
            flutterCommand: FlutterCommand('/nonexistent/flutter'),
            buildMode: BuildMode.debug,
            testServerPort: 8081,
            appServerPort: 8080,
            uninstall: false,
            checkCompatibility: false,
          ),
        );

        final switched = service.restartInto('b_test.dart');
        await _waitFor(() => webRestartCompleted != null);
        webRestartCompleted!();

        expect(await switched, isNull);
        expect(bundle.readAsStringSync(), 'bundle of patrol_test/b_test.dart');
        final refused = await service.restartInto(
          'b_test.dart',
          dartDefines: {'API_URL': 'two'},
        );
        expect(refused?.message, contains('not supported on web'));
        expect(refused?.kind, RestartFailureKind.refused);
      });

      test('refuses a dart-define patrol sets itself', () async {
        final service = await startSession();

        final switched = service.restartInto(
          'b_test.dart',
          dartDefines: {'PATROL_TEST_DIRECTORY': 'patrol_test'},
        );

        final refused = await switched;
        expect(refused?.message, contains('PATROL_TEST_DIRECTORY'));
        expect(refused?.kind, RestartFailureKind.refused);
        verifyNever(
          () => flutterTool.reattach(
            dartDefines: any(named: 'dartDefines'),
            onCompleted: any(named: 'onCompleted'),
            onFailed: any(named: 'onFailed'),
          ),
        );
      });

      test(
        'refuses in a session that runs a bundle it did not generate',
        () async {
          final service = await startSession(options: options);

          final refused = await service.restartInto('b_test.dart');
          expect(refused?.message, contains('bundle'));
          expect(refused?.kind, RestartFailureKind.refused);
          verifyNever(
            () => flutterTool.hotRestart(
              onCompleted: any(named: 'onCompleted'),
              onFailed: any(named: 'onFailed'),
            ),
          );
        },
      );
    });

    test(
      'stops the app and its instrumentation on the device on quit',
      () async {
        final backendNeverExits = Completer<void>();
        when(
          () => androidTestBackend.execute(
            any(),
            any(),
            interruptible: any(named: 'interruptible'),
            showFlutterLogs: any(named: 'showFlutterLogs'),
            hideTestSteps: any(named: 'hideTestSteps'),
            flavor: any(named: 'flavor'),
            clearTestSteps: any(named: 'clearTestSteps'),
            onLogEntry: any(named: 'onLogEntry'),
            videoConfig: any(named: 'videoConfig'),
          ),
        ).thenAnswer((_) => backendNeverExits.future);

        when(
          () => androidTestBackend.stopInstrumentation(any(), any()),
        ).thenAnswer((_) async {});

        // onQuit is what pressing "q" ends up running.
        Future<void> Function()? onQuit;
        final attachNeverCompletes = Completer<void>();
        when(
          () => flutterTool.attachForHotRestart(
            flutterCommand: any(named: 'flutterCommand'),
            deviceId: any(named: 'deviceId'),
            target: any(named: 'target'),
            appId: any(named: 'appId'),
            dartDefines: any(named: 'dartDefines'),
            openDevtools: any(named: 'openDevtools'),
            attachUsingUrl: any(named: 'attachUsingUrl'),
            forwardFlutterLogs: any(named: 'forwardFlutterLogs'),
            removeAdbForwards: any(named: 'removeAdbForwards'),
            onQuit: any(named: 'onQuit'),
          ),
        ).thenAnswer((invocation) {
          onQuit =
              invocation.namedArguments[const Symbol('onQuit')]
                  as Future<void> Function()?;
          return attachNeverCompletes.future;
        });

        unawaited(
          buildService().run(
            const DevelopOptions(
              target: 'onboarding_test.dart',
              flutterCommand: FlutterCommand('flutter'),
              buildMode: BuildMode.debug,
              testServerPort: 8081,
              appServerPort: 8080,
              generateBundle: false,
              uninstall: false,
              checkCompatibility: false,
              packageName: 'com.example.app',
            ),
          ),
        );

        await _waitFor(() => onQuit != null);
        await onQuit!();

        verify(
          () => androidTestBackend.stopInstrumentation(
            'com.example.app',
            androidDevice,
          ),
        ).called(1);
      },
    );

    test(
      'is ready for a web session asked before run picks the device',
      () async {
        final webReady = Completer<void>();
        when(
          () => webTestBackend.hotRestartReady,
        ).thenAnswer((_) => webReady.future);
        when(
          () => flutterTool.hotRestartReady,
        ).thenAnswer((_) => Completer<void>().future);
        when(
          () => flutterTool.attachFailed,
        ).thenAnswer((_) => Completer<String>().future);

        final ready = buildService().hotRestartReady;
        webReady.complete();

        await expectLater(ready.timeout(const Duration(seconds: 1)), completes);
      },
    );

    test('starts the adb server before anything that runs adb', () async {
      var executed = false;
      when(
        () => androidTestBackend.execute(
          any(),
          any(),
          interruptible: any(named: 'interruptible'),
          showFlutterLogs: any(named: 'showFlutterLogs'),
          hideTestSteps: any(named: 'hideTestSteps'),
          flavor: any(named: 'flavor'),
          clearTestSteps: any(named: 'clearTestSteps'),
          onLogEntry: any(named: 'onLogEntry'),
          videoConfig: any(named: 'videoConfig'),
        ),
      ).thenAnswer((_) {
        executed = true;
        return Completer<void>().future;
      });
      when(
        () => flutterTool.attachForHotRestart(
          flutterCommand: any(named: 'flutterCommand'),
          deviceId: any(named: 'deviceId'),
          target: any(named: 'target'),
          appId: any(named: 'appId'),
          dartDefines: any(named: 'dartDefines'),
          openDevtools: any(named: 'openDevtools'),
          attachUsingUrl: any(named: 'attachUsingUrl'),
          forwardFlutterLogs: any(named: 'forwardFlutterLogs'),
          removeAdbForwards: any(named: 'removeAdbForwards'),
          onQuit: any(named: 'onQuit'),
        ),
      ).thenAnswer((_) => Completer<void>().future);

      unawaited(
        buildService().run(
          const DevelopOptions(
            target: 'onboarding_test.dart',
            flutterCommand: FlutterCommand('flutter'),
            buildMode: BuildMode.debug,
            testServerPort: 8081,
            appServerPort: 8080,
            generateBundle: false,
            uninstall: false,
            checkCompatibility: false,
            packageName: 'com.example.app',
          ),
        ),
      );

      await _waitFor(() => executed);

      verifyInOrder([
        androidTestBackend.startAdbServer,
        () => androidTestBackend.execute(
          any(),
          any(),
          interruptible: any(named: 'interruptible'),
          showFlutterLogs: any(named: 'showFlutterLogs'),
          hideTestSteps: any(named: 'hideTestSteps'),
          flavor: any(named: 'flavor'),
          clearTestSteps: any(named: 'clearTestSteps'),
          onLogEntry: any(named: 'onLogEntry'),
          videoConfig: any(named: 'videoConfig'),
        ),
      ]);
    });

    test('passes an interrupt on without the failure message or a test '
        'result', () async {
      when(
        () => androidTestBackend.execute(
          any(),
          any(),
          interruptible: any(named: 'interruptible'),
          showFlutterLogs: any(named: 'showFlutterLogs'),
          hideTestSteps: any(named: 'hideTestSteps'),
          flavor: any(named: 'flavor'),
          clearTestSteps: any(named: 'clearTestSteps'),
          onLogEntry: any(named: 'onLogEntry'),
          videoConfig: any(named: 'videoConfig'),
        ),
      ).thenAnswer((_) async => throwToolInterrupted('the run'));
      when(
        () => flutterTool.attachForHotRestart(
          flutterCommand: any(named: 'flutterCommand'),
          deviceId: any(named: 'deviceId'),
          target: any(named: 'target'),
          appId: any(named: 'appId'),
          dartDefines: any(named: 'dartDefines'),
          openDevtools: any(named: 'openDevtools'),
          attachUsingUrl: any(named: 'attachUsingUrl'),
          forwardFlutterLogs: any(named: 'forwardFlutterLogs'),
          removeAdbForwards: any(named: 'removeAdbForwards'),
          onQuit: any(named: 'onQuit'),
        ),
      ).thenAnswer((_) async {});
      _lastResult = null;

      await expectLater(
        buildService().run(
          const DevelopOptions(
            target: 'onboarding_test.dart',
            flutterCommand: FlutterCommand('flutter'),
            buildMode: BuildMode.debug,
            testServerPort: 8081,
            appServerPort: 8080,
            generateBundle: false,
            uninstall: false,
            checkCompatibility: false,
            packageName: 'com.example.app',
          ),
        ),
        throwsA(isA<ToolInterrupted>()),
      );

      verifyNever(() => logger.err(any(that: contains('please report it'))));
      expect(_lastResult, isNull);
    });

    test('ends normally when the build fails because of a quit', () async {
      final backend = Completer<void>();
      when(
        () => androidTestBackend.execute(
          any(),
          any(),
          interruptible: any(named: 'interruptible'),
          showFlutterLogs: any(named: 'showFlutterLogs'),
          hideTestSteps: any(named: 'hideTestSteps'),
          flavor: any(named: 'flavor'),
          clearTestSteps: any(named: 'clearTestSteps'),
          onLogEntry: any(named: 'onLogEntry'),
          videoConfig: any(named: 'videoConfig'),
        ),
      ).thenAnswer((_) => backend.future);

      // Stopping the instrumentation is what makes Gradle fail the build.
      when(
        () => androidTestBackend.stopInstrumentation(any(), any()),
      ).thenAnswer((_) async {
        backend.completeError(Exception('connectedAndroidTest failed'));
      });

      Future<void> Function()? onQuit;
      when(
        () => flutterTool.attachForHotRestart(
          flutterCommand: any(named: 'flutterCommand'),
          deviceId: any(named: 'deviceId'),
          target: any(named: 'target'),
          appId: any(named: 'appId'),
          dartDefines: any(named: 'dartDefines'),
          openDevtools: any(named: 'openDevtools'),
          attachUsingUrl: any(named: 'attachUsingUrl'),
          forwardFlutterLogs: any(named: 'forwardFlutterLogs'),
          removeAdbForwards: any(named: 'removeAdbForwards'),
          onQuit: any(named: 'onQuit'),
        ),
      ).thenAnswer((invocation) async {
        onQuit =
            invocation.namedArguments[const Symbol('onQuit')]
                as Future<void> Function()?;
      });

      final run = buildService().run(
        const DevelopOptions(
          target: 'onboarding_test.dart',
          flutterCommand: FlutterCommand('flutter'),
          buildMode: BuildMode.debug,
          testServerPort: 8081,
          appServerPort: 8080,
          generateBundle: false,
          uninstall: false,
          checkCompatibility: false,
          packageName: 'com.example.app',
        ),
      );

      await _waitFor(() => onQuit != null);
      await onQuit!();

      await expectLater(run, completes);
      verifyNever(() => logger.err(any()));
    });

    group('quitting with uninstall', () {
      late Completer<void> backend;
      late Future<void> Function()? onQuit;

      void stubSession() {
        backend = Completer<void>();
        onQuit = null;
        when(
          () => androidTestBackend.execute(
            any(),
            any(),
            interruptible: any(named: 'interruptible'),
            showFlutterLogs: any(named: 'showFlutterLogs'),
            hideTestSteps: any(named: 'hideTestSteps'),
            flavor: any(named: 'flavor'),
            clearTestSteps: any(named: 'clearTestSteps'),
            onLogEntry: any(named: 'onLogEntry'),
            videoConfig: any(named: 'videoConfig'),
          ),
        ).thenAnswer((_) => backend.future);
        when(
          () => androidTestBackend.stopInstrumentation(any(), any()),
        ).thenAnswer((_) async {
          if (!backend.isCompleted) {
            backend.completeError(Exception('connectedAndroidTest failed'));
          }
        });
        when(
          () => androidTestBackend.uninstall(any(), any()),
        ).thenAnswer((_) async {});
        when(
          () => flutterTool.attachForHotRestart(
            flutterCommand: any(named: 'flutterCommand'),
            deviceId: any(named: 'deviceId'),
            target: any(named: 'target'),
            appId: any(named: 'appId'),
            dartDefines: any(named: 'dartDefines'),
            openDevtools: any(named: 'openDevtools'),
            attachUsingUrl: any(named: 'attachUsingUrl'),
            forwardFlutterLogs: any(named: 'forwardFlutterLogs'),
            removeAdbForwards: any(named: 'removeAdbForwards'),
            onQuit: any(named: 'onQuit'),
          ),
        ).thenAnswer((invocation) async {
          onQuit =
              invocation.namedArguments[const Symbol('onQuit')]
                  as Future<void> Function()?;
        });
      }

      Future<void> runSession() => buildService().run(
        const DevelopOptions(
          target: 'onboarding_test.dart',
          flutterCommand: FlutterCommand('flutter'),
          buildMode: BuildMode.debug,
          testServerPort: 8081,
          appServerPort: 8080,
          generateBundle: false,
          checkCompatibility: false,
          packageName: 'com.example.app',
        ),
      );

      test('uninstalls the app before the quit handler returns', () async {
        stubSession();
        final run = runSession();

        await _waitFor(() => onQuit != null);
        // The session also uninstalls before it starts the tests.
        clearInteractions(androidTestBackend);
        await onQuit!();

        verify(
          () => androidTestBackend.uninstall(any(), androidDevice),
        ).called(1);

        await expectLater(run, completes);
        verifyNever(() => androidTestBackend.uninstall(any(), any()));
      });

      test(
        'stops the device side on dispose once, also after a quit',
        () async {
          stubSession();
          final run = runSession();

          await _waitFor(() => onQuit != null);
          final stopOnDispose =
              verify(
                    () => androidTestBackend.stopOnDispose(captureAny()),
                  ).captured.single
                  as Future<void> Function();

          await onQuit!();
          await run;
          await stopOnDispose();

          verify(
            () => androidTestBackend.stopInstrumentation(
              'com.example.app',
              androidDevice,
            ),
          ).called(1);
        },
      );

      test('reports no result when the build ends after a quit', () async {
        stubSession();
        // The real backend completes normally once the instrumentation stops.
        when(
          () => androidTestBackend.stopInstrumentation(any(), any()),
        ).thenAnswer((_) async => backend.complete());
        _lastResult = null;
        final run = runSession();

        await _waitFor(() => onQuit != null);
        await onQuit!();
        await run;

        expect(_lastResult, isNull);
      });

      test('quits even when the uninstall never finishes', () {
        fakeAsync((async) {
          stubSession();
          var uninstalls = 0;
          when(() => androidTestBackend.uninstall(any(), any())).thenAnswer(
            // The first uninstall is the one before the tests start.
            (_) =>
                uninstalls++ == 0 ? Future.value() : Completer<void>().future,
          );
          unawaited(runSession());
          async.elapse(const Duration(seconds: 1));
          expect(onQuit, isNotNull);

          var quitDone = false;
          unawaited(onQuit!().then((_) => quitDone = true));
          async.elapse(const Duration(seconds: 1));
          expect(quitDone, isFalse);

          async.elapse(const Duration(seconds: 30));
          expect(quitDone, isTrue);
        });
      });

      test(
        'gives up on the uninstall when the device goes away without a quit',
        () {
          fakeAsync((async) {
            stubSession();
            var uninstalls = 0;
            when(() => androidTestBackend.uninstall(any(), any())).thenAnswer(
              // The first uninstall is the one before the tests start.
              (_) =>
                  uninstalls++ == 0 ? Future.value() : Completer<void>().future,
            );
            unawaited(runSession().then((_) {}, onError: (_) {}));
            async.elapse(const Duration(seconds: 1));

            // The backend ends on its own, as it does when the device is gone.
            backend.complete();
            async.elapse(const Duration(seconds: 1));
            expect(uninstalls, 2);
            verifyNever(() => logger.warn(any()));

            async.elapse(const Duration(seconds: 30));
            verify(
              () => logger.warn(any(that: contains('did not finish'))),
            ).called(1);
          });
        },
      );
    });

    group('iOS logs', () {
      /// Runs a develop session on [device] and reports where the app's logs
      /// were routed, plus the Dart VM service URL plumbing between the iOS
      /// backend and attach (both null when attach reads the URL from
      /// `flutter logs` itself).
      Future<
        ({
          bool fromFlutterLogs,
          bool fromPatrol,
          void Function(String url)? onVmServiceUrl,
          Future<String>? debugUrl,
        })
      >
      runOnIos({
        required String? flavor,
        Device device = iosDevice,
        Completer<void>? backendExit,
      }) async {
        bool? fromFlutterLogs;
        bool? fromPatrol;
        void Function(String url)? onVmServiceUrl;
        Future<String>? debugUrl;

        when(
          () => deviceFinder.find(
            any(),
            flutterCommand: any(named: 'flutterCommand'),
          ),
        ).thenAnswer((_) async => [device]);
        when(() => iosTestBackend.build(any())).thenAnswer((_) async {});
        when(
          () => iosTestBackend.getInstalledAppsEnvVariable(any()),
        ).thenAnswer((_) async => '[]');
        when(
          () => iosTestBackend.execute(
            any(),
            any(),
            interruptible: any(named: 'interruptible'),
            showFlutterLogs: any(named: 'showFlutterLogs'),
            hideTestSteps: any(named: 'hideTestSteps'),
            clearTestSteps: any(named: 'clearTestSteps'),
            onLogEntry: any(named: 'onLogEntry'),
            onVmServiceUrl: any(named: 'onVmServiceUrl'),
            videoConfig: any(named: 'videoConfig'),
          ),
        ).thenAnswer((invocation) {
          fromPatrol =
              invocation.namedArguments[#showFlutterLogs] as bool? ?? false;
          onVmServiceUrl =
              invocation.namedArguments[#onVmServiceUrl]
                  as void Function(String url)?;
          return backendExit?.future ?? Completer<void>().future;
        });
        when(
          () => flutterTool.attachForHotRestart(
            flutterCommand: any(named: 'flutterCommand'),
            deviceId: any(named: 'deviceId'),
            target: any(named: 'target'),
            appId: any(named: 'appId'),
            dartDefines: any(named: 'dartDefines'),
            openDevtools: any(named: 'openDevtools'),
            attachUsingUrl: any(named: 'attachUsingUrl'),
            debugUrl: any(named: 'debugUrl'),
            forwardFlutterLogs: any(named: 'forwardFlutterLogs'),
            removeAdbForwards: any(named: 'removeAdbForwards'),
            onQuit: any(named: 'onQuit'),
          ),
        ).thenAnswer((invocation) {
          fromFlutterLogs =
              invocation.namedArguments[#forwardFlutterLogs] as bool? ?? true;
          debugUrl = invocation.namedArguments[#debugUrl] as Future<String>?;
          return Completer<void>().future;
        });

        unawaited(
          buildService().run(
            DevelopOptions(
              target: options.target,
              flutterCommand: options.flutterCommand,
              buildMode: options.buildMode,
              testServerPort: options.testServerPort,
              appServerPort: options.appServerPort,
              flavor: flavor,
              generateBundle: false,
              uninstall: false,
              checkCompatibility: false,
            ),
          ),
        );

        await _waitFor(() => fromFlutterLogs != null && fromPatrol != null);

        return (
          fromFlutterLogs: fromFlutterLogs!,
          fromPatrol: fromPatrol!,
          onVmServiceUrl: onVmServiceUrl,
          debugUrl: debugUrl,
        );
      }

      // `flutter logs` needs a scheme named Runner, which a flavored project
      // does not have, so the app's logs have to come from Patrol's own stream.
      test('come from Patrol when a flavor is set', () async {
        final routing = await runOnIos(flavor: 'dev');

        expect(routing.fromFlutterLogs, isFalse);
        expect(routing.fromPatrol, isTrue);
        expect(routing.debugUrl, isNull);
      });

      test('come from flutter logs when no flavor is set', () async {
        final routing = await runOnIos(flavor: null);

        expect(routing.fromFlutterLogs, isTrue);
        expect(routing.fromPatrol, isFalse);
        expect(routing.debugUrl, isNull);
      });

      // The simulator attaches by Dart VM service URL, which attach normally
      // reads from `flutter logs`. A flavored project cannot run them, so the
      // URL has to travel from Patrol's own stream to attach.
      test(
        'come from Patrol on a flavored simulator, which also feeds attach the URL',
        () async {
          const url = 'http://127.0.0.1:54296/4crAtS2Ux7w=/';
          final routing = await runOnIos(flavor: 'dev', device: iosSimulator);

          expect(routing.fromFlutterLogs, isFalse);
          expect(routing.fromPatrol, isTrue);

          final debugUrl = routing.debugUrl;
          expect(debugUrl, isNotNull);

          routing.onVmServiceUrl?.call(url);
          routing.onVmServiceUrl?.call('http://127.0.0.1:1/second-launch/');

          await expectLater(debugUrl, completion(url));
        },
      );

      // `flutter logs` starts after the app can have printed the URL, so
      // Patrol's own stream, started before the app, feeds attach the URL too.
      test(
        'come from flutter logs on a flavorless simulator, while Patrol also '
        'feeds attach the URL',
        () async {
          const url = 'http://127.0.0.1:54296/4crAtS2Ux7w=/';
          final routing = await runOnIos(flavor: null, device: iosSimulator);

          expect(routing.fromFlutterLogs, isTrue);
          expect(routing.fromPatrol, isFalse);

          final debugUrl = routing.debugUrl;
          expect(debugUrl, isNotNull);
          routing.onVmServiceUrl?.call(url);
          await expectLater(debugUrl, completion(url));
        },
      );

      // If the app dies before printing the URL, attach must not wait for it
      // forever.
      test('fail the URL wait when the app exits before printing it', () async {
        final backendExit = Completer<void>();
        final routing = await runOnIos(
          flavor: 'dev',
          device: iosSimulator,
          backendExit: backendExit,
        );

        final debugUrl = routing.debugUrl;
        expect(debugUrl, isNotNull);

        backendExit.complete();

        await expectLater(debugUrl, throwsA(isA<ToolExit>()));
      });
    });

    group('resolveFlutterLogs', () {
      test('falls back to Patrol on a flavored iOS project', () {
        final result = DevelopService.resolveFlutterLogs(
          targetPlatform: TargetPlatform.iOS,
          flavor: 'dev',
          showFlutterLogs: false,
        );

        expect(result.showFlutterLogs, isTrue);
        expect(result.forwardFlutterLogs, isFalse);
      });

      test('uses flutter logs on a flavorless iOS project', () {
        final result = DevelopService.resolveFlutterLogs(
          targetPlatform: TargetPlatform.iOS,
          flavor: null,
          showFlutterLogs: false,
        );

        expect(result.showFlutterLogs, isFalse);
        expect(result.forwardFlutterLogs, isTrue);
      });

      test('uses flutter logs on a flavored Android project', () {
        final result = DevelopService.resolveFlutterLogs(
          targetPlatform: TargetPlatform.android,
          flavor: 'dev',
          showFlutterLogs: false,
        );

        expect(result.showFlutterLogs, isFalse);
        expect(result.forwardFlutterLogs, isTrue);
      });

      test('honors an explicit request on a flavorless Android project', () {
        final result = DevelopService.resolveFlutterLogs(
          targetPlatform: TargetPlatform.android,
          flavor: null,
          showFlutterLogs: true,
        );

        expect(result.showFlutterLogs, isTrue);
        expect(result.forwardFlutterLogs, isTrue);
      });
    });
  });

  group('shouldAttachUsingUrl', () {
    Device device(TargetPlatform platform, {required bool real}) => Device(
      name: 'device',
      id: 'device',
      targetPlatform: platform,
      real: real,
    );

    test('is true on macOS', () {
      expect(
        shouldAttachUsingUrl(device(TargetPlatform.macOS, real: true)),
        isTrue,
      );
    });

    test('is true on the iOS simulator', () {
      expect(
        shouldAttachUsingUrl(device(TargetPlatform.iOS, real: false)),
        isTrue,
      );
    });

    test('is false on a physical iOS device', () {
      expect(
        shouldAttachUsingUrl(device(TargetPlatform.iOS, real: true)),
        isFalse,
      );
    });

    test('is false on Android', () {
      expect(
        shouldAttachUsingUrl(device(TargetPlatform.android, real: false)),
        isFalse,
      );
    });

    test('is false on web', () {
      expect(
        shouldAttachUsingUrl(device(TargetPlatform.web, real: false)),
        isFalse,
      );
    });

    test('is false on Windows', () {
      expect(
        shouldAttachUsingUrl(device(TargetPlatform.windows, real: false)),
        isFalse,
      );
    });
  });
}

TestCompletionResult? _lastResult;

/// Polls [condition] until it becomes true or a generous deadline elapses,
/// failing the test on timeout instead of hanging forever.
Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Condition was not met within the timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
