import 'package:patrol_cli/src/android/android_test_layout.dart';
import 'package:patrol_cli/src/crossplatform/app_options.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:patrol_cli/src/ios/ios_test_backend.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:patrol_cli/src/windows/windows_app_options.dart';
import 'package:test/test.dart';

import '../src/fixtures.dart';

void main() {
  const flutterCommand = FlutterCommand('flutter');

  group('FlutterAppOptions.toFlutterTestDiscoveryInvocation', () {
    const flutterOptions = FlutterAppOptions(
      command: flutterCommand,
      target: 'patrol_test/test_bundle.dart',
      buildMode: BuildMode.debug,
      flavor: null,
      buildName: null,
      buildNumber: null,
      dartDefines: {'TARGET_ENV': 'staging'},
      dartDefineFromFilePaths: [],
    );

    test('runs only the explorer test and forwards the dart-defines', () {
      final invocation = flutterOptions.toFlutterTestDiscoveryInvocation(
        manifestOutputPath: '/tmp/manifest.json',
        targetPlatform: TargetPlatform.iOS,
      );

      expect(
        invocation,
        equals([
          'flutter',
          'test',
          'patrol_test/test_bundle.dart',
          '--suppress-analytics',
          // Restricting the run to the explorer keeps the user's setUp/tearDown
          // (however they were registered) from executing during discovery.
          '--plain-name',
          'patrol_test_explorer',
          '--dart-define',
          'PATROL_TEST_DISCOVERY=true',
          '--dart-define',
          'PATROL_MANIFEST_OUTPUT=/tmp/manifest.json',
          // The run happens on the host, so the bundle is told which platform
          // it's discovering for (this backs `patrolTargetPlatform`).
          '--dart-define',
          'PATROL_TEST_DISCOVERY_PLATFORM=ios',
          '--dart-define',
          'TARGET_ENV=staging',
        ]),
      );
    });

    test('reports the platform each backend builds for', () {
      String platformDefine(TargetPlatform targetPlatform) {
        final invocation = flutterOptions.toFlutterTestDiscoveryInvocation(
          manifestOutputPath: '/tmp/manifest.json',
          targetPlatform: targetPlatform,
        );
        return invocation.firstWhere(
          (arg) => arg.startsWith('PATROL_TEST_DISCOVERY_PLATFORM='),
        );
      }

      expect(
        platformDefine(TargetPlatform.android),
        'PATROL_TEST_DISCOVERY_PLATFORM=android',
      );
      expect(
        platformDefine(TargetPlatform.macOS),
        'PATROL_TEST_DISCOVERY_PLATFORM=macos',
      );
    });
  });

  group('AndroidAppOptions', () {
    late AndroidAppOptions options;

    group('correctly encodes default invocation', () {
      test('on Windows', () {
        const flutterOptions = FlutterAppOptions(
          command: flutterCommand,
          target: r'C:\Users\john\app\patrol_test\app_test.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: ['somePath.json', 'someOtherPath.json'],
        );
        options = const AndroidAppOptions(
          flutter: flutterOptions,
          appServerPort: 1,
          testServerPort: 2,
          uninstall: false,
          testLayout: AndroidTestLayout.selfInstrumenting,
        );

        final invocation = options.toGradleAssembleTestInvocation(
          isWindows: true,
        );
        expect(
          invocation,
          equals([
            r'.\gradlew.bat',
            ':patrolTest:assembleDebug',
            r'-Ptarget=C:\Users\john\app\patrol_test\app_test.dart',
            '-Pandroid.injected.androidTest.leaveApksInstalledAfterRun=true',
            '-Papp-server-port=1',
            '-Ptest-server-port=2',
            '-Ppatrol-enabled=true',
          ]),
        );
      });

      test('on macOS', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: '/Users/john/app/patrol_test/app_test.dart',
          buildMode: BuildMode.release,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: ['somePath.json', 'someOtherPath.json'],
        );
        options = const AndroidAppOptions(
          flutter: flutterOpts,
          appServerPort: 1,
          testServerPort: 2,
          uninstall: false,
          testLayout: AndroidTestLayout.selfInstrumenting,
        );

        final invocation = options.toGradleAssembleTestInvocation(
          isWindows: false,
        );
        expect(
          invocation,
          equals([
            './gradlew',
            ':patrolTest:assembleRelease',
            '-Ptarget=/Users/john/app/patrol_test/app_test.dart',
            '-Pandroid.injected.androidTest.leaveApksInstalledAfterRun=true',
            '-Papp-server-port=1',
            '-Ptest-server-port=2',
            '-Ppatrol-enabled=true',
          ]),
        );
      });
    });

    test('appends the androidTestUtil export when requested', () {
      const flutterOpts = FlutterAppOptions(
        command: flutterCommand,
        target: '/app/patrol_test/app_test.dart',
        buildMode: BuildMode.debug,
        flavor: null,
        buildName: null,
        buildNumber: null,
        dartDefines: {},
        dartDefineFromFilePaths: [],
      );
      options = const AndroidAppOptions(
        flutter: flutterOpts,
        appServerPort: 1,
        testServerPort: 2,
        uninstall: true,
        testLayout: AndroidTestLayout.inApp,
      );

      final invocation = options.toGradleAssembleTestInvocation(
        isWindows: false,
        testUtilExport: (
          initScript: '/app/build/patrol/export.gradle',
          outputDir: '/app/build/patrol/android_test_util',
        ),
      );
      expect(
        invocation,
        equals([
          './gradlew',
          ':app:assembleDebugAndroidTest',
          '-Ptarget=/app/patrol_test/app_test.dart',
          '-Papp-server-port=1',
          '-Ptest-server-port=2',
          '-Ppatrol-enabled=true',
          ':app:patrolExportAndroidTestUtil',
          '--init-script',
          '/app/build/patrol/export.gradle',
          '-Ppatrol-test-util-dir=/app/build/patrol/android_test_util',
        ]),
      );
    });

    group('correctly encodes customized invocation', () {
      const dartDefines = {
        'EMAIL': 'user@example.com',
        'PASSWORD': 'ny4ncat',
        'foo': 'bar',
      };

      test('on Windows', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: r'C:\Users\john\app\patrol_test\app_test.dart',
          buildMode: BuildMode.release,
          flavor: 'dev',
          buildName: null,
          buildNumber: null,
          dartDefines: dartDefines,
          dartDefineFromFilePaths: [],
        );
        options = const AndroidAppOptions(
          flutter: flutterOpts,
          appServerPort: 1,
          testServerPort: 2,
          uninstall: true,
          testLayout: AndroidTestLayout.selfInstrumenting,
        );

        final invocation = options.toGradleAssembleTestInvocation(
          isWindows: true,
        );
        expect(
          invocation,
          equals([
            r'.\gradlew.bat',
            ':patrolTest:assembleDevRelease',
            r'-Ptarget=C:\Users\john\app\patrol_test\app_test.dart',
            '-Pdart-defines=RU1BSUw9dXNlckBleGFtcGxlLmNvbQ==,UEFTU1dPUkQ9bnk0bmNhdA==,Zm9vPWJhcg==',
            '-Papp-server-port=1',
            '-Ptest-server-port=2',
            '-Ppatrol-enabled=true',
          ]),
        );
      });

      test('on macOS', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: '/Users/john/app/patrol_test/app_test.dart',
          buildMode: BuildMode.debug,
          flavor: 'dev',
          buildName: null,
          buildNumber: null,
          dartDefines: dartDefines,
          dartDefineFromFilePaths: [],
        );
        options = const AndroidAppOptions(
          flutter: flutterOpts,
          appServerPort: 1,
          testServerPort: 2,
          uninstall: true,
          testLayout: AndroidTestLayout.selfInstrumenting,
        );

        final invocation = options.toGradleAssembleTestInvocation(
          isWindows: false,
        );
        expect(
          invocation,
          equals([
            './gradlew',
            ':patrolTest:assembleDevDebug',
            '-Ptarget=/Users/john/app/patrol_test/app_test.dart',
            '-Pdart-defines=RU1BSUw9dXNlckBleGFtcGxlLmNvbQ==,UEFTU1dPUkQ9bnk0bmNhdA==,Zm9vPWJhcg==',
            '-Papp-server-port=1',
            '-Ptest-server-port=2',
            '-Ppatrol-enabled=true',
          ]),
        );
      });

      test('on macOS with no uninstall', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: '/Users/john/app/patrol_test/app_test.dart',
          buildMode: BuildMode.debug,
          flavor: 'dev',
          buildName: null,
          buildNumber: null,
          dartDefines: dartDefines,
          dartDefineFromFilePaths: [],
        );
        options = const AndroidAppOptions(
          flutter: flutterOpts,
          appServerPort: 1,
          testServerPort: 2,
          uninstall: false,
          testLayout: AndroidTestLayout.selfInstrumenting,
        );

        final invocation = options.toGradleConnectedTestInvocation(
          isWindows: false,
        );
        expect(
          invocation,
          equals([
            './gradlew',
            ':patrolTest:connectedDevDebugAndroidTest',
            '-Ptarget=/Users/john/app/patrol_test/app_test.dart',
            '-Pdart-defines=RU1BSUw9dXNlckBleGFtcGxlLmNvbQ==,UEFTU1dPUkQ9bnk0bmNhdA==,Zm9vPWJhcg==',
            '-Pandroid.injected.androidTest.leaveApksInstalledAfterRun=true',
            '-Papp-server-port=1',
            '-Ptest-server-port=2',
            '-Ppatrol-enabled=true',
          ]),
        );
      });

      test('with a runtime app id override', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: '/Users/john/app/patrol_test/app_test.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );
        options = const AndroidAppOptions(
          flutter: flutterOpts,
          appServerPort: 1,
          testServerPort: 2,
          uninstall: true,
          testLayout: AndroidTestLayout.selfInstrumenting,
        );

        final invocation = options.toGradleConnectedTestInvocation(
          isWindows: false,
          targetAppId: 'com.example.app',
        );
        expect(
          invocation,
          equals([
            './gradlew',
            ':patrolTest:connectedDebugAndroidTest',
            '-Ptarget=/Users/john/app/patrol_test/app_test.dart',
            '-Papp-server-port=1',
            '-Ptest-server-port=2',
            '-Ppatrol-enabled=true',
            '-Pandroid.testInstrumentationRunnerArguments.patrolAppId=com.example.app',
          ]),
        );
      });
    });
  });

  group('AndroidAppOptions in-app layout', () {
    const flutterOpts = FlutterAppOptions(
      command: flutterCommand,
      target: 'patrol_test/test_bundle.dart',
      buildMode: BuildMode.debug,
      flavor: 'dev',
      buildName: null,
      buildNumber: null,
      dartDefines: {},
      dartDefineFromFilePaths: [],
    );
    const options = AndroidAppOptions(
      flutter: flutterOpts,
      appServerPort: 1,
      testServerPort: 2,
      uninstall: true,
      testLayout: AndroidTestLayout.inApp,
    );

    test('assembles the app androidTest APK', () {
      expect(
        options
            .toGradleAssembleTestInvocation(isWindows: false)
            .take(2)
            .toList(),
        ['./gradlew', ':app:assembleDevDebugAndroidTest'],
      );
    });

    test('runs connected tests from app', () {
      expect(
        options
            .toGradleConnectedTestInvocation(isWindows: false)
            .take(2)
            .toList(),
        ['./gradlew', ':app:connectedDevDebugAndroidTest'],
      );
    });
  });

  group('IOSAppOptions', () {
    late IOSAppOptions options;

    group(
      'correctly encodes default xcodebuild invocation for simulator with dartDefineFromFile path',
      () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/app_test.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: ['somePath.json', 'someOtherPath.json'],
        );

        setUp(() {
          options = IOSAppOptions(
            flutter: flutterOpts,
            scheme: 'Runner',
            configuration: 'Debug',
            simulator: true,
            osVersion: 'latest',
            testServerPort: 8081,
            appServerPort: 8082,
          );
        });

        test('when building tests', () {
          final flutterInvocation = options.toFlutterBuildInvocation(
            flutterOpts.buildMode,
          );

          expect(
            flutterInvocation,
            equals([
              ...['flutter', 'build', 'ios'],
              '--no-version-check',
              '--suppress-analytics',
              ...['--config-only', '--no-codesign', '--debug', '--simulator'],
              ...['--target', 'patrol_test/app_test.dart'],
              ...['--dart-define-from-file', 'somePath.json'],
              ...['--dart-define-from-file', 'someOtherPath.json'],
            ]),
          );

          final xcodebuildInvocation = options.buildForTestingInvocation();

          expect(
            xcodebuildInvocation,
            equals([
              ...['xcodebuild', 'build-for-testing'],
              ...['-workspace', 'Runner.xcworkspace'],
              ...['-scheme', 'Runner'],
              ...['-configuration', 'Debug'],
              ...['-sdk', 'iphonesimulator'],
              ...['-destination', 'generic/platform=iOS Simulator'],
              '-quiet',
              ...['-derivedDataPath', '../build/ios_integ'],
              r'OTHER_LDFLAGS=$(inherited) -weak_framework XCTest -F$(PLATFORM_DIR)/Developer/Library/Frameworks -L$(PLATFORM_DIR)/Developer/usr/lib',
              r'OTHER_CFLAGS=$(inherited) -D PATROL_ENABLED=1 -D FULL_ISOLATION=0 -D CLEAR_PERMISSIONS=0 -D PATROL_SCREENSHOT_ON_FAILURE=0',
            ]),
          );
        });

        test('when executing tests', () {
          const xcTestRunPath =
              '/Users/charlie/awesome_app/build/ios_integ/Build/Products/Runner_iphonesimulator16.4-arm64-x86_64.xctestrun';

          final xcodebuildInvocation = options.testWithoutBuildingInvocation(
            iosDevice,
            xcTestRunPath: xcTestRunPath,
            resultBundlePath: '',
          );

          expect(
            xcodebuildInvocation,
            equals([
              ...['xcodebuild', 'test-without-building'],
              ...['-xctestrun', xcTestRunPath],
              ...['-only-testing', 'RunnerUITests/RunnerUITests'],
              ...['-destination', 'platform=iOS,id=$iosDeviceId'],
              ...['-destination-timeout', '1'],
              ...['-resultBundlePath', ''],
            ]),
          );
        });
      },
    );

    group(
      'correctly encodes default xcodebuild invocation for simulator without dartDefineFromFile path',
      () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/app_test.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        setUp(() {
          options = IOSAppOptions(
            flutter: flutterOpts,
            scheme: 'Runner',
            configuration: 'Debug',
            simulator: true,
            osVersion: '17.5',
            testServerPort: 8081,
            appServerPort: 8082,
          );
        });

        test('when building tests', () {
          final flutterInvocation = options.toFlutterBuildInvocation(
            flutterOpts.buildMode,
          );

          expect(
            flutterInvocation,
            equals([
              ...['flutter', 'build', 'ios'],
              '--no-version-check',
              '--suppress-analytics',
              ...['--config-only', '--no-codesign', '--debug', '--simulator'],
              ...['--target', 'patrol_test/app_test.dart'],
            ]),
          );

          final xcodebuildInvocation = options.buildForTestingInvocation();

          expect(
            xcodebuildInvocation,
            equals([
              ...['xcodebuild', 'build-for-testing'],
              ...['-workspace', 'Runner.xcworkspace'],
              ...['-scheme', 'Runner'],
              ...['-configuration', 'Debug'],
              ...['-sdk', 'iphonesimulator'],
              ...['-destination', 'generic/platform=iOS Simulator'],
              '-quiet',
              ...['-derivedDataPath', '../build/ios_integ'],
              r'OTHER_LDFLAGS=$(inherited) -weak_framework XCTest -F$(PLATFORM_DIR)/Developer/Library/Frameworks -L$(PLATFORM_DIR)/Developer/usr/lib',
              r'OTHER_CFLAGS=$(inherited) -D PATROL_ENABLED=1 -D FULL_ISOLATION=0 -D CLEAR_PERMISSIONS=0 -D PATROL_SCREENSHOT_ON_FAILURE=0',
            ]),
          );
        });

        test('when executing tests', () {
          const xcTestRunPath =
              '/Users/charlie/awesome_app/build/ios_integ/Build/Products/Runner_iphonesimulator16.4-arm64-x86_64.xctestrun';

          final xcodebuildInvocation = options.testWithoutBuildingInvocation(
            iosDevice,
            xcTestRunPath: xcTestRunPath,
            resultBundlePath: '',
          );

          expect(
            xcodebuildInvocation,
            equals([
              ...['xcodebuild', 'test-without-building'],
              ...['-xctestrun', xcTestRunPath],
              ...['-only-testing', 'RunnerUITests/RunnerUITests'],
              ...['-destination', 'platform=iOS,id=$iosDeviceId'],
              ...['-destination-timeout', '1'],
              ...['-resultBundlePath', ''],
            ]),
          );
        });
      },
    );

    test('builds for the selected simulator when it is known', () {
      options = IOSAppOptions(
        flutter: const FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/app_test.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        ),
        scheme: 'Runner',
        configuration: 'Debug',
        simulator: true,
        simulatorId: 'SIM-UDID',
        osVersion: 'latest',
        testServerPort: 8081,
        appServerPort: 8082,
      );

      expect(
        options.buildForTestingInvocation(),
        containsAllInOrder([
          ...['-sdk', 'iphonesimulator'],
          ...['-destination', 'platform=iOS Simulator,id=SIM-UDID'],
        ]),
      );
    });

    group('correctly encodes customized xcodebuild invocation for real device', () {
      const flutterOpts = FlutterAppOptions(
        command: flutterCommand,
        target: 'patrol_test/app_test.dart',
        buildMode: BuildMode.release,
        flavor: 'prod',
        buildName: '1.2.3',
        buildNumber: '123',
        dartDefines: {
          'EMAIL': 'user@example.com',
          'PASSWORD': 'ny4ncat',
          'foo': 'bar',
        },
        dartDefineFromFilePaths: [],
      );

      setUp(() {
        options = IOSAppOptions(
          flutter: flutterOpts,
          scheme: 'prod',
          configuration: 'Release-prod',
          simulator: false,
          osVersion: 'latest',
          testServerPort: 8081,
          appServerPort: 8082,
          fullIsolation: true,
          screenshotOnFailure: true,
        );
      });

      test('when building tests', () {
        final flutterInvocation = options.toFlutterBuildInvocation(
          flutterOpts.buildMode,
        );

        expect(
          flutterInvocation,
          equals([
            ...['flutter', 'build', 'ios'],
            '--no-version-check',
            '--suppress-analytics',
            ...['--config-only', '--no-codesign', '--release'],
            ...['--flavor', 'prod'],
            ...['--build-name', '1.2.3'],
            ...['--build-number', '123'],
            ...['--target', 'patrol_test/app_test.dart'],
            ...['--dart-define', 'EMAIL=user@example.com'],
            ...['--dart-define', 'PASSWORD=ny4ncat'],
            ...['--dart-define', 'foo=bar'],
          ]),
        );

        final xcodebuildInvocation = options.buildForTestingInvocation();

        expect(
          xcodebuildInvocation,
          equals([
            ...['xcodebuild', 'build-for-testing'],
            ...['-workspace', 'Runner.xcworkspace'],
            ...['-scheme', 'prod'],
            ...['-configuration', 'Release-prod'],
            ...['-sdk', 'iphoneos'],
            ...['-destination', 'generic/platform=iOS'],
            '-quiet',
            ...['-derivedDataPath', '../build/ios_integ'],
            r'OTHER_LDFLAGS=$(inherited) -weak_framework XCTest -F$(PLATFORM_DIR)/Developer/Library/Frameworks -L$(PLATFORM_DIR)/Developer/usr/lib',
            r'OTHER_CFLAGS=$(inherited) -D PATROL_ENABLED=1 -D FULL_ISOLATION=1 -D CLEAR_PERMISSIONS=0 -D PATROL_SCREENSHOT_ON_FAILURE=1',
          ]),
        );
      });
    });

    group('works when device name contains a comma', () {
      setUp(() {
        options = IOSAppOptions(
          flutter: const FlutterAppOptions(
            command: flutterCommand,
            target: 'patrol_test/app_test.dart',
            buildMode: BuildMode.debug,
            flavor: null,
            buildName: null,
            buildNumber: null,
            dartDefines: {},
            dartDefineFromFilePaths: [],
          ),
          scheme: 'Runner',
          configuration: 'Debug',
          simulator: false,
          osVersion: 'latest',
          testServerPort: 8081,
          appServerPort: 8082,
        );
      });

      test('testWithoutBuildingInvocation', () {
        const deviceWithCommaInName = Device(
          name: 'Test, test device',
          id: iosDeviceId,
          targetPlatform: TargetPlatform.iOS,
          real: true,
        );

        const xcTestRunPath =
            '/Users/charlie/awesome_app/build/ios_integ/Build/Products/Runner_iphoneos.xctestrun';

        final xcodebuildInvocation = options.testWithoutBuildingInvocation(
          deviceWithCommaInName,
          xcTestRunPath: xcTestRunPath,
          resultBundlePath: '',
        );

        expect(
          xcodebuildInvocation,
          equals([
            ...['xcodebuild', 'test-without-building'],
            ...['-xctestrun', xcTestRunPath],
            ...['-only-testing', 'RunnerUITests/RunnerUITests'],
            ...['-destination', 'platform=iOS,id=$iosDeviceId'],
            ...['-destination-timeout', '1'],
            ...['-resultBundlePath', ''],
          ]),
        );
      });
    });

    const realDevice = Device(
      name: 'iPhone',
      id: iosDeviceId,
      targetPlatform: TargetPlatform.iOS,
      real: true,
    );

    test('one -only-testing per selector, target-prefixed', () {
      final invocation = options.testWithoutBuildingInvocation(
        realDevice,
        xcTestRunPath: 'run.xctestrun',
        resultBundlePath: '',
        onlyTesting: [
          'PatrolGeneratedTests_example_test',
          'PatrolGeneratedTests_app_test/test_taps',
        ],
        staticRunner: true,
      );

      expect(
        invocation,
        containsAllInOrder(<String>[
          '-only-testing',
          'RunnerUITests/PatrolGeneratedTests_example_test',
          '-only-testing',
          'RunnerUITests/PatrolGeneratedTests_app_test/test_taps',
        ]),
      );
      // The base class holds no tests, so it must not be selected.
      expect(invocation, isNot(contains('RunnerUITests/RunnerUITests')));
    });

    test('static runner with nothing selected leaves the run unrestricted', () {
      final invocation = options.testWithoutBuildingInvocation(
        realDevice,
        xcTestRunPath: 'run.xctestrun',
        resultBundlePath: '',
        staticRunner: true,
      );

      expect(invocation, isNot(contains('-only-testing')));
    });
  });

  group('MacOSAppOptions', () {
    late MacOSAppOptions options;

    group('correctly encodes Flutter build invocation with build flags', () {
      test('with build name and number', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/app_test.dart',
          buildMode: BuildMode.release,
          flavor: 'prod',
          buildName: '2.1.0',
          buildNumber: '210',
          dartDefines: {'ENV': 'production'},
          dartDefineFromFilePaths: [],
        );

        options = MacOSAppOptions(
          flutter: flutterOpts,
          scheme: 'prod',
          configuration: 'Release-prod',
          appServerPort: 8082,
          testServerPort: 8081,
        );

        final flutterInvocation = options.toFlutterBuildInvocation(
          flutterOpts.buildMode,
        );

        expect(
          flutterInvocation,
          equals([
            ...['flutter', 'build', 'macos'],
            '--no-version-check',
            '--suppress-analytics',
            ...['--config-only', '--release'],
            ...['--flavor', 'prod'],
            ...['--build-name', '2.1.0'],
            ...['--build-number', '210'],
            ...['--target', 'patrol_test/app_test.dart'],
            ...['--dart-define', 'ENV=production'],
          ]),
        );
      });

      test('without build name and number', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/app_test.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        options = MacOSAppOptions(
          flutter: flutterOpts,
          scheme: 'Runner',
          configuration: 'Debug',
          appServerPort: 8082,
          testServerPort: 8081,
        );

        final flutterInvocation = options.toFlutterBuildInvocation(
          flutterOpts.buildMode,
        );

        expect(
          flutterInvocation,
          equals([
            ...['flutter', 'build', 'macos'],
            '--no-version-check',
            '--suppress-analytics',
            ...['--config-only', '--debug'],
            ...['--target', 'patrol_test/app_test.dart'],
          ]),
        );
      });
    });
  });

  group('MacOSAppOptions.testWithoutBuildingInvocation', () {
    const macos = Device(
      name: 'macos',
      id: 'macos',
      targetPlatform: TargetPlatform.macOS,
      real: true,
    );
    final options = MacOSAppOptions(
      flutter: const FlutterAppOptions(
        command: flutterCommand,
        target: 'patrol_test/test_bundle.dart',
        buildMode: BuildMode.debug,
        flavor: null,
        buildName: null,
        buildNumber: null,
        dartDefines: {},
        dartDefineFromFilePaths: [],
      ),
      scheme: 'Runner',
      configuration: 'Debug',
      appServerPort: 8082,
      testServerPort: 8081,
    );

    test('runtime runner selects the RunnerUITests class', () {
      final invocation = options.testWithoutBuildingInvocation(
        macos,
        xcTestRunPath: 'run.xctestrun',
        resultBundlePath: '',
      );

      expect(
        invocation,
        containsAllInOrder(<String>[
          '-only-testing',
          'RunnerUITests/RunnerUITests',
        ]),
      );
    });

    test('one -only-testing per selector, target-prefixed', () {
      final invocation = options.testWithoutBuildingInvocation(
        macos,
        xcTestRunPath: 'run.xctestrun',
        resultBundlePath: '',
        onlyTesting: [
          'PatrolGeneratedTests_example_test',
          'PatrolGeneratedTests_app_test/test_taps',
        ],
        staticRunner: true,
      );

      expect(
        invocation,
        containsAllInOrder(<String>[
          '-only-testing',
          'RunnerUITests/PatrolGeneratedTests_example_test',
          '-only-testing',
          'RunnerUITests/PatrolGeneratedTests_app_test/test_taps',
        ]),
      );
      expect(invocation, isNot(contains('RunnerUITests/RunnerUITests')));
    });

    test('static runner with nothing selected leaves the run unrestricted', () {
      final invocation = options.testWithoutBuildingInvocation(
        macos,
        xcTestRunPath: 'run.xctestrun',
        resultBundlePath: '',
        staticRunner: true,
      );

      expect(invocation, isNot(contains('-only-testing')));
    });
  });

  group('LinuxAppOptions', () {
    test('encodes a customized flutter build linux invocation', () {
      const options = LinuxAppOptions(
        flutter: FlutterAppOptions(
          command: FlutterCommand('fvm', ['flutter']),
          target: 'patrol_test/test_bundle.dart',
          buildMode: BuildMode.profile,
          flavor: 'staging',
          buildName: '2.1.0',
          buildNumber: '210',
          dartDefines: {'ENV': 'staging', 'PATROL_APP_SERVER_PORT': '8082'},
          dartDefineFromFilePaths: ['config/staging.json'],
          noTreeShakeIcons: true,
        ),
        appServerPort: 8082,
      );

      expect(
        options.toFlutterBuildInvocation(BuildMode.profile),
        equals([
          ...['fvm', 'flutter', 'build', 'linux'],
          '--no-version-check',
          '--suppress-analytics',
          '--profile',
          ...['--flavor', 'staging'],
          ...['--build-name', '2.1.0'],
          ...['--build-number', '210'],
          '--no-tree-shake-icons',
          ...['--target', 'patrol_test/test_bundle.dart'],
          ...['--dart-define', 'ENV=staging'],
          ...['--dart-define', 'PATROL_APP_SERVER_PORT=8082'],
          ...['--dart-define-from-file', 'config/staging.json'],
        ]),
      );
    });

    test('encodes a flutter run invocation for develop', () {
      const options = LinuxAppOptions(
        flutter: FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/develop_bundle.dart',
          buildMode: BuildMode.debug,
          flavor: 'dev',
          // flutter run doesn't take these, so they're left out.
          buildName: '1.0.0',
          buildNumber: '1',
          dartDefines: {'PATROL_HOT_RESTART': 'true'},
          dartDefineFromFilePaths: ['config/dev.json'],
        ),
        appServerPort: 8082,
      );

      expect(
        options.toFlutterRunInvocation(deviceId: 'linux'),
        equals([
          ...['flutter', 'run'],
          '--no-version-check',
          '--suppress-analytics',
          ...['-d', 'linux'],
          '--debug',
          ...['--flavor', 'dev'],
          ...['--target', 'patrol_test/develop_bundle.dart'],
          ...['--dart-define', 'PATROL_HOT_RESTART=true'],
          ...['--dart-define-from-file', 'config/dev.json'],
        ]),
      );
    });
  });

  group('WebAppOptions', () {
    late WebAppOptions options;

    group('correctly encodes Flutter build invocation', () {
      test('with minimal configuration', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/app_test.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        options = const WebAppOptions(flutter: flutterOpts);

        final flutterInvocation = options.toFlutterBuildInvocation();

        expect(
          flutterInvocation,
          equals([
            'flutter',
            'build',
            'web',
            '--target=patrol_test/app_test.dart',
            '--debug',
          ]),
        );
      });

      test('with release build mode', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'integration_test/app_test.dart',
          buildMode: BuildMode.release,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        options = const WebAppOptions(flutter: flutterOpts);

        final flutterInvocation = options.toFlutterBuildInvocation();

        expect(
          flutterInvocation,
          equals([
            'flutter',
            'build',
            'web',
            '--target=integration_test/app_test.dart',
            '--release',
          ]),
        );
      });

      test('with dart defines', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/app_test.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {
            'EMAIL': 'user@example.com',
            'PASSWORD': 'ny4ncat',
            'API_KEY': 'secret123',
          },
          dartDefineFromFilePaths: [],
        );

        options = const WebAppOptions(flutter: flutterOpts);

        final flutterInvocation = options.toFlutterBuildInvocation();

        expect(
          flutterInvocation,
          equals([
            'flutter',
            'build',
            'web',
            '--target=patrol_test/app_test.dart',
            '--debug',
            '--dart-define=EMAIL=user@example.com',
            '--dart-define=PASSWORD=ny4ncat',
            '--dart-define=API_KEY=secret123',
          ]),
        );
      });

      test('with dart define from file paths', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/app_test.dart',
          buildMode: BuildMode.release,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: ['defines.json', 'secrets.env'],
        );

        options = const WebAppOptions(flutter: flutterOpts);

        final flutterInvocation = options.toFlutterBuildInvocation();

        expect(
          flutterInvocation,
          equals([
            'flutter',
            'build',
            'web',
            '--target=patrol_test/app_test.dart',
            '--release',
            '--dart-define-from-file=defines.json',
            '--dart-define-from-file=secrets.env',
          ]),
        );
      });

      test('with both dart defines and dart define from file', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/web_test.dart',
          buildMode: BuildMode.profile,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {'ENV': 'production', 'DEBUG_MODE': 'false'},
          dartDefineFromFilePaths: ['config.json'],
        );

        options = const WebAppOptions(flutter: flutterOpts);

        final flutterInvocation = options.toFlutterBuildInvocation();

        expect(
          flutterInvocation,
          equals([
            'flutter',
            'build',
            'web',
            '--target=patrol_test/web_test.dart',
            '--profile',
            '--dart-define=ENV=production',
            '--dart-define=DEBUG_MODE=false',
            '--dart-define-from-file=config.json',
          ]),
        );
      });

      test('with custom flutter command arguments', () {
        const customFlutterCommand = FlutterCommand('flutter', [
          '--verbose',
          '--no-pub',
        ]);

        const flutterOpts = FlutterAppOptions(
          command: customFlutterCommand,
          target: 'test/my_test.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        options = const WebAppOptions(flutter: flutterOpts);

        final flutterInvocation = options.toFlutterBuildInvocation();

        expect(
          flutterInvocation,
          equals([
            'flutter',
            '--verbose',
            '--no-pub',
            'build',
            'web',
            '--target=test/my_test.dart',
            '--debug',
          ]),
        );
      });

      test('flavor is ignored for web builds', () {
        // Note: Web builds don't support flavors, so this should be handled
        // by not including --flavor in the command
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/app_test.dart',
          buildMode: BuildMode.release,
          flavor: 'production', // This should be ignored for web
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        options = const WebAppOptions(flutter: flutterOpts);

        final flutterInvocation = options.toFlutterBuildInvocation();

        // Verify that --flavor is NOT included in the invocation
        expect(
          flutterInvocation,
          equals([
            'flutter',
            'build',
            'web',
            '--target=patrol_test/app_test.dart',
            '--release',
          ]),
        );
        expect(flutterInvocation, isNot(contains('--flavor')));
      });
    });

    group('toEnvironmentVariables', () {
      const flutterOpts = FlutterAppOptions(
        command: flutterCommand,
        target: 'patrol_test/app_test.dart',
        buildMode: BuildMode.debug,
        flavor: null,
        buildName: null,
        buildNumber: null,
        dartDefines: {},
        dartDefineFromFilePaths: [],
      );

      test('omits unset options', () {
        options = const WebAppOptions(flutter: flutterOpts);

        expect(options.toEnvironmentVariables(), isEmpty);
      });

      test('includes only the options that were set', () {
        options = const WebAppOptions(
          flutter: flutterOpts,
          timeout: 30000,
          headless: true,
          channel: 'chrome',
        );

        expect(
          options.toEnvironmentVariables(),
          equals({
            'PATROL_WEB_TIMEOUT': '30000',
            'PATROL_WEB_HEADLESS': 'true',
            'PATROL_WEB_CHANNEL': 'chrome',
          }),
        );
      });

      test('stringifies every supported option', () {
        options = const WebAppOptions(
          flutter: flutterOpts,
          retries: 2,
          video: 'on',
          timeout: 30000,
          workers: 4,
          reporter: 'html',
          locale: 'en-US',
          timezone: 'UTC',
          colorScheme: 'dark',
          geolocation: '{"latitude":1,"longitude":2}',
          permissions: '["geolocation"]',
          userAgent: 'test-agent',
          viewport: '{"width":800,"height":600}',
          globalTimeout: 60000,
          shard: '1/2',
          headless: false,
          browserArgs: '["--no-sandbox"]',
          channel: 'msedge',
          executablePath: '/usr/bin/chromium',
          slowMo: 100,
          chromiumSandbox: false,
          downloadsPath: '/tmp/downloads',
          ignoreDefaultArgs: 'true',
          proxy: '{"server":"http://localhost:8080"}',
          browserTimeout: 5000,
          tracesDir: '/tmp/traces',
          bypassCsp: true,
          ignoreHttpsErrors: true,
          offline: false,
          httpCredentials: '{"username":"user","password":"pass"}',
          extraHttpHeaders: '{"X-Test":"1"}',
          screenshot: 'only-on-failure',
          trace: 'retain-on-failure',
          storageState: '/tmp/state.json',
          acceptDownloads: true,
          coverageDir: '/tmp/coverage',
        );

        expect(
          options.toEnvironmentVariables(),
          equals({
            'PATROL_WEB_RETRIES': '2',
            'PATROL_WEB_VIDEO': 'on',
            'PATROL_WEB_TIMEOUT': '30000',
            'PATROL_WEB_WORKERS': '4',
            'PATROL_WEB_REPORTER': 'html',
            'PATROL_WEB_LOCALE': 'en-US',
            'PATROL_WEB_TIMEZONE': 'UTC',
            'PATROL_WEB_COLOR_SCHEME': 'dark',
            'PATROL_WEB_GEOLOCATION': '{"latitude":1,"longitude":2}',
            'PATROL_WEB_PERMISSIONS': '["geolocation"]',
            'PATROL_WEB_USER_AGENT': 'test-agent',
            'PATROL_WEB_VIEWPORT': '{"width":800,"height":600}',
            'PATROL_WEB_GLOBAL_TIMEOUT': '60000',
            'PATROL_WEB_SHARD': '1/2',
            'PATROL_WEB_HEADLESS': 'false',
            'PATROL_WEB_BROWSER_ARGS': '["--no-sandbox"]',
            'PATROL_WEB_CHANNEL': 'msedge',
            'PATROL_WEB_EXECUTABLE_PATH': '/usr/bin/chromium',
            'PATROL_WEB_SLOW_MO': '100',
            'PATROL_WEB_CHROMIUM_SANDBOX': 'false',
            'PATROL_WEB_DOWNLOADS_PATH': '/tmp/downloads',
            'PATROL_WEB_IGNORE_DEFAULT_ARGS': 'true',
            'PATROL_WEB_PROXY': '{"server":"http://localhost:8080"}',
            'PATROL_WEB_BROWSER_TIMEOUT': '5000',
            'PATROL_WEB_TRACES_DIR': '/tmp/traces',
            'PATROL_WEB_BYPASS_CSP': 'true',
            'PATROL_WEB_IGNORE_HTTPS_ERRORS': 'true',
            'PATROL_WEB_OFFLINE': 'false',
            'PATROL_WEB_HTTP_CREDENTIALS':
                '{"username":"user","password":"pass"}',
            'PATROL_WEB_EXTRA_HTTP_HEADERS': '{"X-Test":"1"}',
            'PATROL_WEB_SCREENSHOT': 'only-on-failure',
            'PATROL_WEB_TRACE': 'retain-on-failure',
            'PATROL_WEB_STORAGE_STATE': '/tmp/state.json',
            'PATROL_WEB_ACCEPT_DOWNLOADS': 'true',
            'PATROL_WEB_COVERAGE_DIR': '/tmp/coverage',
          }),
        );
      });
    });
  });

  group('WindowsAppOptions', () {
    late WindowsAppOptions options;

    group('correctly encodes Flutter build invocation', () {
      test('with minimal configuration', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/app_test.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        options = const WindowsAppOptions(
          flutter: flutterOpts,
          appServerPort: 8082,
          testServerPort: 8081,
        );

        expect(
          options.toFlutterBuildInvocation(BuildMode.debug),
          equals([
            'flutter',
            'build',
            'windows',
            '--no-version-check',
            '--suppress-analytics',
            '--debug',
            '--target',
            'patrol_test/app_test.dart',
          ]),
        );
      });

      test('with release build mode', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'integration_test/app_test.dart',
          buildMode: BuildMode.release,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        options = const WindowsAppOptions(
          flutter: flutterOpts,
          appServerPort: 1,
          testServerPort: 2,
        );

        expect(
          options.toFlutterBuildInvocation(BuildMode.release),
          equals([
            'flutter',
            'build',
            'windows',
            '--no-version-check',
            '--suppress-analytics',
            '--release',
            '--target',
            'integration_test/app_test.dart',
          ]),
        );
      });

      test('with dart defines and dart define from file', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/windows_test.dart',
          buildMode: BuildMode.profile,
          flavor: null,
          buildName: '1.2.3',
          buildNumber: '42',
          dartDefines: {'ENV': 'ci', 'DEBUG_MODE': 'false'},
          dartDefineFromFilePaths: ['config.json'],
        );

        options = const WindowsAppOptions(
          flutter: flutterOpts,
          appServerPort: 8082,
          testServerPort: 8081,
        );

        expect(
          options.toFlutterBuildInvocation(BuildMode.profile),
          equals([
            'flutter',
            'build',
            'windows',
            '--no-version-check',
            '--suppress-analytics',
            '--profile',
            '--build-name',
            '1.2.3',
            '--build-number',
            '42',
            '--target',
            'patrol_test/windows_test.dart',
            '--dart-define',
            'ENV=ci',
            '--dart-define',
            'DEBUG_MODE=false',
            '--dart-define-from-file',
            'config.json',
          ]),
        );
      });

      test('with flavor and no-tree-shake-icons', () {
        const flutterOpts = FlutterAppOptions(
          command: flutterCommand,
          target: 'patrol_test/app_test.dart',
          buildMode: BuildMode.debug,
          flavor: 'dev',
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
          noTreeShakeIcons: true,
        );

        options = const WindowsAppOptions(
          flutter: flutterOpts,
          appServerPort: 8082,
          testServerPort: 8081,
        );

        expect(
          options.toFlutterBuildInvocation(BuildMode.debug),
          equals([
            'flutter',
            'build',
            'windows',
            '--no-version-check',
            '--suppress-analytics',
            '--debug',
            '--no-tree-shake-icons',
            '--flavor',
            'dev',
            '--target',
            'patrol_test/app_test.dart',
          ]),
        );
      });

      test('with custom flutter command arguments', () {
        const customFlutterCommand = FlutterCommand('flutter', [
          '--verbose',
          '--no-pub',
        ]);

        const flutterOpts = FlutterAppOptions(
          command: customFlutterCommand,
          target: 'test/my_test.dart',
          buildMode: BuildMode.debug,
          flavor: null,
          buildName: null,
          buildNumber: null,
          dartDefines: {},
          dartDefineFromFilePaths: [],
        );

        options = const WindowsAppOptions(
          flutter: flutterOpts,
          appServerPort: 8082,
          testServerPort: 8081,
        );

        expect(
          options.toFlutterBuildInvocation(BuildMode.debug),
          equals([
            'flutter',
            '--verbose',
            '--no-pub',
            'build',
            'windows',
            '--no-version-check',
            '--suppress-analytics',
            '--debug',
            '--target',
            'test/my_test.dart',
          ]),
        );
      });
    });
  });

  group('toKernelAssembleInvocation', () {
    const outputDir = '/app/build/patrol/kernel';
    const dartDefines = {'EMAIL': 'user@example.com', 'foo': 'bar'};

    FlutterAppOptions flutterOpts({String? flavor}) => FlutterAppOptions(
      command: flutterCommand,
      target: '/app/patrol_test/test_bundle.dart',
      buildMode: BuildMode.debug,
      flavor: flavor,
      buildName: null,
      buildNumber: null,
      dartDefines: dartDefines,
      dartDefineFromFilePaths: [],
    );

    const commonArgs = [
      'flutter',
      'assemble',
      '--no-version-check',
      '--suppress-analytics',
      '--output=$outputDir',
      '-dTargetFile=/app/patrol_test/test_bundle.dart',
      '-dBuildMode=debug',
      'kernel_snapshot_program',
    ];

    test('on Android passes the same defines as Gradle', () {
      final options = AndroidAppOptions(
        flutter: flutterOpts(flavor: 'dev'),
        appServerPort: 1,
        testServerPort: 2,
        uninstall: false,
        testLayout: AndroidTestLayout.selfInstrumenting,
      );

      final gradleDefines = options
          .toGradleAssembleInvocation(isWindows: false)
          .singleWhere((arg) => arg.startsWith('-Pdart-defines='))
          .substring('-Pdart-defines='.length);

      expect(
        options.toKernelAssembleInvocation(outputDir: outputDir),
        equals([
          ...commonArgs,
          '-dTargetPlatform=android',
          '-dTrackWidgetCreation=true',
          '-dFlavor=dev',
          '--DartDefines=$gradleDefines',
        ]),
      );
    });

    test('on Android passes an empty flavor without one, as Gradle does', () {
      final options = AndroidAppOptions(
        flutter: flutterOpts(),
        appServerPort: 1,
        testServerPort: 2,
        uninstall: false,
        testLayout: AndroidTestLayout.selfInstrumenting,
      );

      expect(
        options.toKernelAssembleInvocation(outputDir: outputDir),
        contains('-dFlavor='),
      );
    });

    test('on iOS passes the given defines and the flavor', () {
      final options = IOSAppOptions(
        flutter: flutterOpts(flavor: 'dev'),
        scheme: 'dev',
        configuration: 'Debug-dev',
        simulator: true,
        osVersion: 'latest',
        appServerPort: 1,
        testServerPort: 2,
      );

      expect(
        options.toKernelAssembleInvocation(
          outputDir: outputDir,
          dartDefines: {'FLUTTER_VERSION': '3.47.8'},
          defaultFlavor: 'prod',
        ),
        equals([
          ...commonArgs,
          '-dTargetPlatform=ios',
          '-dTrackWidgetCreation=false',
          '-dFlavor=dev',
          '--DartDefines=RkxVVFRFUl9WRVJTSU9OPTMuNDcuOA==',
        ]),
      );
    });

    for (final (defaultFlavor, matcher) in [
      (null, isNot(contains(startsWith('-dFlavor')))),
      ('dev', contains('-dFlavor=dev')),
    ]) {
      test('on iOS without a flavor passes default flavor $defaultFlavor', () {
        final options = IOSAppOptions(
          flutter: flutterOpts(),
          scheme: 'Runner',
          configuration: 'Debug',
          simulator: true,
          osVersion: 'latest',
          appServerPort: 1,
          testServerPort: 2,
        );

        expect(
          options.toKernelAssembleInvocation(
            outputDir: outputDir,
            dartDefines: dartDefines,
            defaultFlavor: defaultFlavor,
          ),
          matcher,
        );
      });
    }
  });
}
