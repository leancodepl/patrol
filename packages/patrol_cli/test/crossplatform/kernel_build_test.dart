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
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:platform/testing.dart';
import 'package:test/test.dart';

import '../src/mocks.dart';

void main() {
  late FileSystem fs;
  late Directory rootDirectory;
  late MockProcessManager processManager;
  late MockLogger logger;
  late List<String> assembleInvocation;
  late int assembleExitCode;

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
    logger = MockLogger();
    assembleExitCode = 0;

    when(() => logger.task(any())).thenReturn(MockTask());

    when(
      () =>
          processManager.run(any(), runInShell: true, workingDirectory: '/app'),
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
      return ProcessResult(0, assembleExitCode, '', '');
    });
  });

  group('AndroidTestBackend.buildKernel', () {
    late AndroidTestBackend backend;

    setUp(() {
      backend = AndroidTestBackend(
        adb: MockAdb(),
        processManager: processManager,
        platform: TestNativePlatform(),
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
          testLayout: AndroidTestLayout.selfInstrumenting,
        ),
      );

      expect(kernel.path, '/app/build/patrol/kernel/android/app.dill');
      expect(kernel.readAsStringSync(), 'kernel');
      expect(assembleInvocation, contains('-dTargetPlatform=android'));
      expect(decodedDartDefines(assembleInvocation), {'FOO': 'bar'});
    });

    test('fails when flutter assemble fails', () async {
      assembleExitCode = 1;

      await expectLater(
        () => backend.buildKernel(
          AndroidAppOptions(
            flutter: flutterOpts(),
            appServerPort: 1,
            testServerPort: 2,
            uninstall: false,
            testLayout: AndroidTestLayout.selfInstrumenting,
          ),
        ),
        throwsA(isA<ToolExit>()),
      );
    });
  });

  group('IOSTestBackend.buildKernel', () {
    late IOSTestBackend backend;
    late Map<String, String> flutterVersion;

    setUp(() {
      flutterVersion = {
        'frameworkVersion': '3.47.8',
        'channel': 'stable',
        'repositoryUrl': 'https://github.com/flutter/flutter.git',
        'frameworkRevision': '737ba8f885dc774b53b442759999a312c9461e4e',
        'engineRevision': 'cf636b1dfb818dd6a3ff16e390e93b1a036969c8',
        'dartSdkVersion': '3.13.7',
      };
      backend = IOSTestBackend(
        processManager: processManager,
        platform: TestNativePlatform(),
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
        (_) async => ProcessResult(0, 0, jsonEncode(flutterVersion), ''),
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
        defaultFlavor: null,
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
        defaultFlavor: null,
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
        defaultFlavor: null,
      );

      final defines = decodedDartDefines(assembleInvocation);
      expect(defines, containsPair('FLUTTER_BUILD_NAME', '1.2.3'));
      expect(defines, isNot(contains('FLUTTER_BUILD_NUMBER')));
    });

    for (final (version, buildName, gitUrl) in [
      ('3.44.9', null, 'unknown source'),
      ('3.47.8', '1.2.3', 'null'),
    ]) {
      test('on Flutter $version without a git remote', () async {
        flutterVersion
          ..['frameworkVersion'] = version
          ..['repositoryUrl'] = 'unknown source';

        await backend.buildKernel(
          iosOpts(flutterOpts()),
          dartDefines: const {},
          appVersion: '1.2.3+4',
          defaultFlavor: null,
        );

        final defines = decodedDartDefines(assembleInvocation);
        expect(defines['FLUTTER_BUILD_NAME'], buildName);
        expect(defines['FLUTTER_GIT_URL'], gitUrl);
      });
    }

    test('keeps a revision of 10 characters or fewer', () async {
      flutterVersion['frameworkRevision'] = '';

      await backend.buildKernel(
        iosOpts(flutterOpts()),
        dartDefines: const {},
        appVersion: '1.2.3+4',
        defaultFlavor: null,
      );

      expect(
        decodedDartDefines(assembleInvocation),
        containsPair('FLUTTER_FRAMEWORK_REVISION', ''),
      );
    });

    test('falls back to the default flavor', () async {
      await backend.buildKernel(
        iosOpts(flutterOpts()),
        dartDefines: const {},
        appVersion: '1.2.3+4',
        defaultFlavor: 'dev',
      );

      expect(assembleInvocation, contains('-dFlavor=dev'));
    });

    test('builds the release App.framework with the same defines', () async {
      when(
        () => processManager.run([
          'xcrun',
          '--sdk',
          'iphoneos',
          '--show-sdk-path',
        ], runInShell: true),
      ).thenAnswer((_) async => ProcessResult(0, 0, '/sdk\n', ''));

      final framework = await backend.buildAppFramework(
        iosOpts(flutterOpts()),
        dartDefines: {'FOO': 'bar'},
        appVersion: '1.2.3+4',
        defaultFlavor: 'dev',
      );

      expect(framework.path, '/app/build/patrol/app_framework/App.framework');
      expect(
        assembleInvocation,
        containsAll([
          '-dBuildMode=release',
          '-dFlavor=dev',
          '-dSdkRoot=/sdk',
          '-dSrcRoot=/app/ios',
        ]),
      );
      expect(assembleInvocation.last, 'release_ios_bundle_flutter_assets');
      expect(
        decodedDartDefines(assembleInvocation),
        allOf(
          containsPair('FOO', 'bar'),
          containsPair('FLUTTER_BUILD_NAME', '1.2.3'),
          containsPair('FLUTTER_VERSION', '3.47.8'),
        ),
      );
    });
  });
}
