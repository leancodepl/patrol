import 'dart:convert';

import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:patrol_cli/src/android/android_test_backend.dart';
import 'package:patrol_cli/src/android/android_test_layout.dart';
import 'package:patrol_cli/src/reuse_build/android_kernel_swapper.dart';
import 'package:patrol_cli/src/reuse_build/build_reuse.dart';
import 'package:patrol_cli/src/reuse_build/native_fingerprint.dart';
import 'package:platform/testing.dart';
import 'package:test/test.dart';

import '../src/mocks.dart';

void main() {
  late MemoryFileSystem fs;
  late Directory root;

  setUp(() {
    fs = MemoryFileSystem.test();
    root = fs.directory('/app')..createSync();
  });

  File touch(String path) => fs.file('/app/$path')..createSync(recursive: true);

  group('AndroidApks', () {
    void writeApk(String path, {required String variant}) {
      final apk = touch(path);
      apk.parent
          .childFile('output-metadata.json')
          .writeAsStringSync(
            jsonEncode({
              'applicationId': 'com.example',
              'variantName': variant,
              'elements': [
                {'outputFile': apk.basename},
              ],
            }),
          );
    }

    for (final (layout, testApk, testVariant) in [
      (
        AndroidTestLayout.selfInstrumenting,
        'build/patrolTest/outputs/apk/dev/debug/patrolTest-dev-debug.apk',
        'devDebug',
      ),
      (
        AndroidTestLayout.inApp,
        'build/app/outputs/apk/androidTest/dev/debug/'
            'app-dev-debug-androidTest.apk',
        'devDebugAndroidTest',
      ),
    ]) {
      test('locateBuilt finds the APKs of a ${layout.name} build', () {
        writeApk('build/app/outputs/apk/debug/app-debug.apk', variant: 'debug');
        writeApk(
          'build/app/outputs/apk/dev/debug/app-dev-debug.apk',
          variant: 'devDebug',
        );
        expect(
          AndroidApks.locateBuilt(root, layout: layout, flavor: 'dev'),
          isNull,
        );

        writeApk(testApk, variant: testVariant);
        final apks = AndroidApks.locateBuilt(
          root,
          layout: layout,
          flavor: 'dev',
        );

        expect(apks!.app.path, endsWith('app-dev-debug.apk'));
        expect(apks.test.path, endsWith(testApk));
      });
    }

    for (final testApk in [
      'patrolTest-debug.apk',
      'app-debug-androidTest.apk',
    ]) {
      test('fromDirectory tells $testApk from the app', () {
        touch('apks/app-debug.apk');
        touch('apks/$testApk');

        final apks = AndroidApks.fromDirectory(root.childDirectory('apks'));

        expect(apks.app.basename, 'app-debug.apk');
        expect(apks.test.basename, testApk);
      });
    }
  });

  group('BuildReuseCache', () {
    late BuildReuseCache cache;
    const inputs = NativeBuildInputs(
      platform: ReusePlatform.android,
      flavor: null,
      buildName: null,
      buildNumber: null,
      appServerPort: 8082,
      testServerPort: 8081,
    );

    final f1 = NativeFingerprint({'android/app/build.gradle': '1'});
    final f2 = NativeFingerprint({'android/app/build.gradle': '2'});

    setUp(() {
      cache = BuildReuseCache(
        rootDirectory: root,
        processManager: MockProcessManager(),
        platform: TestNativePlatform(operatingSystem: NativePlatform.macOS),
        logger: MockLogger(),
      );
    });

    test('reuses a recorded build', () {
      final apk = touch('build/app/outputs/apk/debug/app-debug.apk');
      cache.record(inputs, fingerprint: f1, artifacts: [apk]);

      expect(
        cache.whyNotReusable(inputs, fingerprint: f1, artifacts: [apk]),
        isNull,
      );
    });

    test('does not reuse without a recorded build', () {
      final apk = touch('build/app/outputs/apk/debug/app-debug.apk');
      expect(
        cache.whyNotReusable(inputs, fingerprint: f1, artifacts: [apk]),
        'no build recorded yet',
      );
    });

    test('does not reuse when the fingerprint differs', () {
      final apk = touch('build/app/outputs/apk/debug/app-debug.apk');
      cache.record(inputs, fingerprint: f1, artifacts: [apk]);

      expect(
        cache.whyNotReusable(inputs, fingerprint: f2, artifacts: [apk]),
        'changed: android/app/build.gradle',
      );
    });

    test('does not reuse a build that changed since', () {
      final apk = touch('build/app/outputs/apk/debug/app-debug.apk');
      cache.record(inputs, fingerprint: f1, artifacts: [apk]);
      apk.setLastModifiedSync(DateTime(2030));

      expect(
        cache.whyNotReusable(inputs, fingerprint: f1, artifacts: [apk]),
        'the last build changed since it was recorded',
      );
    });

    test('does not reuse a build that is gone', () {
      final apk = touch('build/app/outputs/apk/debug/app-debug.apk');
      cache.record(inputs, fingerprint: f1, artifacts: [apk]);
      apk.deleteSync();

      expect(
        cache.whyNotReusable(inputs, fingerprint: f1, artifacts: [apk]),
        'the last build is gone',
      );
    });

    test('keeps flavors apart', () {
      final apk = touch('build/app/outputs/apk/debug/app-debug.apk');
      cache.record(inputs, fingerprint: f1, artifacts: [apk]);

      const dev = NativeBuildInputs(
        platform: ReusePlatform.android,
        flavor: 'dev',
        buildName: null,
        buildNumber: null,
        appServerPort: 8082,
        testServerPort: 8081,
      );
      expect(
        cache.whyNotReusable(dev, fingerprint: f1, artifacts: [apk]),
        'no build recorded yet',
      );
    });
  });

  group('AndroidTestBackend.orchestratorInvocation', () {
    test('runs the instrumentation through the orchestrator', () {
      expect(
        AndroidTestBackend.orchestratorInvocation(
          instrumentation:
              'com.example.test/pl.leancode.patrol.PatrolJUnitRunner',
          clearPackageData: true,
        ),
        r'CLASSPATH=$(pm path androidx.test.services) app_process / '
        'androidx.test.services.shellexecutor.ShellMain am instrument -w '
        '-e clearPackageData true -e targetInstrumentation '
        'com.example.test/pl.leancode.patrol.PatrolJUnitRunner '
        'androidx.test.orchestrator/androidx.test.orchestrator.AndroidTestOrchestrator',
      );
    });

    test('runs only the given classes against the given app', () {
      expect(
        AndroidTestBackend.orchestratorInvocation(
          instrumentation: 'a/b',
          clearPackageData: false,
          classArg: 'com.example.PatrolGeneratedTests_a,com.example.B',
          targetAppId: 'com.example',
        ),
        contains(
          '-e class com.example.PatrolGeneratedTests_a,com.example.B '
          '-e patrolAppId com.example '
          '-e targetInstrumentation a/b',
        ),
      );
    });

    test('leaves clearPackageData out when the app does not set it', () {
      expect(
        AndroidTestBackend.orchestratorInvocation(
          instrumentation: 'a/b',
          clearPackageData: false,
        ),
        isNot(contains('clearPackageData')),
      );
    });
  });
}
