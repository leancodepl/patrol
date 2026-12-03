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
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:platform/platform.dart';
import 'package:test/test.dart';

import '../src/mocks.dart';

void main() {
  late FileSystem fs;
  late Directory rootDirectory;
  late MockProcessManager processManager;
  late MockProcess process;
  late MockLogger logger;
  late List<String> assembleInvocation;

  FlutterAppOptions flutterOpts({String? buildName, String? buildNumber}) =>
      FlutterAppOptions(
        command: const FlutterCommand('flutter'),
        target: '/app/patrol_test/test_bundle.dart',
        flavor: null,
        buildMode: BuildMode.debug,
        dartDefines: const {'FOO': 'bar'},
        dartDefineFromFilePaths: const [],
        buildName: buildName,
        buildNumber: buildNumber,
      );

  Map<String, String> decodedDartDefines(List<String> invocation) {
    final encoded = invocation
        .singleWhere((arg) => arg.startsWith('--DartDefines='))
        .substring('--DartDefines='.length);
    return {
      for (final define in encoded.split(','))
        if (utf8.decode(base64Decode(define)).split('=') case [
          final key,
          final value,
        ])
          key: value,
    };
  }

  setUp(() {
    fs = MemoryFileSystem.test();
    rootDirectory = fs.directory('/app')..createSync();
    processManager = MockProcessManager();
    process = MockProcess();
    logger = MockLogger();

    when(() => logger.task(any())).thenReturn(MockTask());
    when(() => process.stdout).thenAnswer((_) => const Stream.empty());
    when(() => process.stderr).thenAnswer((_) => const Stream.empty());
    when(() => process.kill()).thenReturn(true);
    when(() => process.exitCode).thenAnswer((_) async => 0);

    when(
      () => processManager.start(
        any(),
        runInShell: true,
        workingDirectory: '/app',
      ),
    ).thenAnswer((invocation) async {
      assembleInvocation = invocation.positionalArguments.first as List<String>;
      final outputDir = assembleInvocation
          .singleWhere((arg) => arg.startsWith('--output='))
          .substring('--output='.length);
      fs.file('/app/.dart_tool/flutter_build/abc/app.dill')
        ..createSync(recursive: true)
        ..writeAsStringSync('kernel');
      fs
          .directory(outputDir)
          .childFile('.last_build_id')
          .writeAsStringSync('abc');
      return process;
    });
  });

  group('AndroidTestBackend.buildKernel', () {
    late AndroidTestBackend backend;

    setUp(() {
      backend = AndroidTestBackend(
        adb: MockAdb(),
        processManager: processManager,
        platform: FakePlatform(),
        rootDirectory: rootDirectory,
        parentDisposeScope: DisposeScope(),
        logger: logger,
      );
    });

    test('copies the compiled app.dill to the output directory', () async {
      final kernel = await backend.buildKernel(
        AndroidAppOptions(
          flutter: flutterOpts(),
          appServerPort: 1,
          testServerPort: 2,
          uninstall: false,
        ),
      );

      expect(kernel.path, '/app/build/patrol/kernel/android/app.dill');
      expect(kernel.readAsStringSync(), 'kernel');
      expect(assembleInvocation, contains('-dTargetPlatform=android'));
      expect(decodedDartDefines(assembleInvocation), {'FOO': 'bar'});
    });

    test('fails when flutter assemble fails', () async {
      when(() => process.exitCode).thenAnswer((_) async => 1);

      await expectLater(
        () => backend.buildKernel(
          AndroidAppOptions(
            flutter: flutterOpts(),
            appServerPort: 1,
            testServerPort: 2,
            uninstall: false,
          ),
        ),
        throwsA(isA<ToolExit>()),
      );
    });
  });

  group('IOSTestBackend.buildKernel', () {
    late IOSTestBackend backend;

    setUp(() {
      backend = IOSTestBackend(
        processManager: processManager,
        platform: FakePlatform(),
        fs: fs,
        rootDirectory: rootDirectory,
        parentDisposeScope: DisposeScope(),
        logger: logger,
      );

      when(
        () => processManager.run([
          'flutter',
          '--no-version-check',
          '--suppress-analytics',
          '--version',
          '--machine',
        ], runInShell: true),
      ).thenAnswer(
        (_) async => ProcessResult(
          0,
          0,
          jsonEncode({
            'frameworkVersion': '3.47.8',
            'channel': 'stable',
            'repositoryUrl': 'https://github.com/flutter/flutter.git',
            'frameworkRevision': '737ba8f885dc774b53b442759999a312c9461e4e',
            'engineRevision': 'cf636b1dfb818dd6a3ff16e390e93b1a036969c8',
            'dartSdkVersion': '3.13.7',
          }),
          '',
        ),
      );
    });

    IOSAppOptions iosOpts(FlutterAppOptions flutter) => IOSAppOptions(
      flutter: flutter,
      scheme: 'Runner',
      configuration: 'Debug',
      simulator: true,
      osVersion: 'latest',
      appServerPort: 1,
      testServerPort: 2,
    );

    test('adds the defines flutter build ios adds', () async {
      final kernel = await backend.buildKernel(
        iosOpts(flutterOpts()),
        dartDefines: {'FOO': 'bar', 'FROM_FILE': '1'},
        appVersion: '1.2.3+4',
      );

      expect(kernel.path, '/app/build/patrol/kernel/ios/app.dill');
      expect(kernel.readAsStringSync(), 'kernel');
      expect(assembleInvocation, contains('-dTargetPlatform=ios'));
      expect(decodedDartDefines(assembleInvocation), {
        'FOO': 'bar',
        'FROM_FILE': '1',
        'FLUTTER_BUILD_NAME': '1.2.3',
        'FLUTTER_BUILD_NUMBER': '4',
        'FLUTTER_VERSION': '3.47.8',
        'FLUTTER_CHANNEL': 'stable',
        'FLUTTER_GIT_URL': 'https://github.com/flutter/flutter.git',
        'FLUTTER_FRAMEWORK_REVISION': '737ba8f885',
        'FLUTTER_ENGINE_REVISION': 'cf636b1dfb',
        'FLUTTER_DART_VERSION': '3.13.7',
      });
    });

    test('prefers --build-name and --build-number over pubspec', () async {
      await backend.buildKernel(
        iosOpts(flutterOpts(buildName: '9.9.9', buildNumber: '99')),
        dartDefines: const {},
        appVersion: '1.2.3+4',
      );

      expect(
        decodedDartDefines(assembleInvocation),
        allOf(
          containsPair('FLUTTER_BUILD_NAME', '9.9.9'),
          containsPair('FLUTTER_BUILD_NUMBER', '99'),
        ),
      );
    });

    test('omits the build number when pubspec has none', () async {
      await backend.buildKernel(
        iosOpts(flutterOpts()),
        dartDefines: const {},
        appVersion: '1.2.3',
      );

      final defines = decodedDartDefines(assembleInvocation);
      expect(defines, containsPair('FLUTTER_BUILD_NAME', '1.2.3'));
      expect(defines, isNot(contains('FLUTTER_BUILD_NUMBER')));
    });
  });
}
