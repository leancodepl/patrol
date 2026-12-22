import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:patrol_cli/src/base/extensions/platform.dart';
import 'package:patrol_cli/src/test_bundler.dart';
import 'package:platform/testing.dart';
import 'package:test/test.dart';

import 'src/common.dart';
import 'src/mocks.dart';

Directory _initFakeFs(FileSystem fs, NativePlatform platform) {
  // Create home directory
  fs.directory(fs.path.join(platform.home)).createSync(recursive: true);
  fs.currentDirectory = platform.home;

  final projectRootDir = fs.directory(
    fs.path.join(platform.home, 'awesome_app'),
  )..createSync();
  fs.currentDirectory = projectRootDir;
  fs.directory('patrol_test').createSync();
  return projectRootDir;
}

void main() {
  _test(initFakePlatform(NativePlatform.macOS));
  _test(initFakePlatform(NativePlatform.windows));
}

void _test(NativePlatform platform) {
  const testDirectory = 'patrol_test';

  group('(${platform.operatingSystem}) TestBundler', () {
    late FileSystem fs;
    late TestBundler testBundler;

    setUp(() {
      fs = MemoryFileSystem.test(style: platform.fileSystemStyle);
      final projectRootDir = _initFakeFs(fs, platform);
      testBundler = TestBundler(
        projectRoot: projectRootDir,
        logger: MockLogger(),
      );
    });

    test('writes the manifest tests into a generated bundle', () {
      testBundler.createTestBundle(
        testDirectory,
        [fs.path.join('patrol_test', 'example_test.dart')],
        null,
        null,
      );
      final bundle = testBundler.getBundledTestFile(testDirectory);
      expect(
        bundle.readAsStringSync(),
        contains('const List<String>? _patrolManifestTests = null;'),
      );

      final written = writeManifestTestsToBundle(bundle, [
        'example_test plain',
        r'example_test costs $5 and "quotes" \ slash',
      ]);

      expect(written, isTrue);
      final contents = bundle.readAsStringSync();
      expect(contents, contains('  "example_test plain",\n'));
      expect(
        contents,
        contains(r'  "example_test costs \$5 and \"quotes\" \\ slash",'),
      );
      expect(contents, isNot(contains('_patrolManifestTests = null')));
      expect(contents, contains('manifestTests: _patrolManifestTests'));

      // Writing again replaces the previous list.
      writeManifestTestsToBundle(bundle, ['example_test other']);
      final rewritten = bundle.readAsStringSync();
      expect(rewritten, contains('"example_test other"'));
      expect(rewritten, isNot(contains('"example_test plain"')));
    });

    test('leaves a bundle without the manifest section alone', () {
      final bundle = fs.file('custom_bundle.dart')
        ..writeAsStringSync('void main() {}');

      expect(writeManifestTestsToBundle(bundle, ['a b']), isFalse);
      expect(bundle.readAsStringSync(), 'void main() {}');
    });

    test('throws ArgumentError when no tests are given', () {
      expect(
        () => testBundler.createTestBundle(testDirectory, [], null, null),
        throwsArgumentError,
      );
    });

    test('generates imports from relative paths', () {
      // given
      final tests = [
        fs.path.join('patrol_test', 'example_test.dart'),
        fs.path.join('patrol_test', 'example', 'example_test.dart'),
      ];

      // when
      final imports = testBundler.generateImports(testDirectory, tests);

      /// then
      expect(imports, r'''
import 'example_test.dart' as example_test$;
import 'example/example_test.dart' as example__example_test$;''');
    });

    test(
      'resolves relative paths against project root, not the process CWD',
      () {
        // given
        // Relative targets must be resolved against the project root even when
        // the CLI is invoked from a different working directory (supported
        // since patrol_cli 3.2.1). Here the CWD is a nested subdirectory.
        fs.directory(fs.path.join('patrol_test', 'nested')).createSync();
        fs.currentDirectory = fs.path.join('patrol_test', 'nested');

        final tests = [fs.path.join('patrol_test', 'example_test.dart')];

        // when
        final imports = testBundler.generateImports(testDirectory, tests);
        final groupsCode = testBundler.generateGroupsCode(testDirectory, tests);

        // then
        expect(imports, r"import 'example_test.dart' as example_test$;");
        expect(groupsCode, r"group('example_test', example_test$.main);");
      },
    );

    test('generates imports from absolute paths', () {
      // given
      final tests = [
        fs.path.join(
          platform.home,
          'awesome_app',
          'patrol_test',
          'example_test.dart',
        ),
        fs.path.join(
          platform.home,
          'awesome_app',
          'patrol_test',
          'example/example_test.dart',
        ),
      ];

      // when
      final imports = testBundler.generateImports(testDirectory, tests);

      /// then
      expect(imports, r'''
import 'example_test.dart' as example_test$;
import 'example/example_test.dart' as example__example_test$;''');
    });

    test('generates clean imports from non-native path forms (#1428)', () {
      // Non-native target forms must still resolve to a relative import:
      // forward-slash absolute paths (`patrol develop`/MCP) and `.\`-prefixed
      // paths (PowerShell tab-completion).
      final absoluteNative = fs.path.join(
        platform.home,
        'awesome_app',
        'patrol_test',
        'example_test.dart',
      );

      // Forward-slash absolute path (e.g. `c:/Users/.../example_test.dart`).
      final forwardSlashAbsolute = absoluteNative.replaceAll(r'\', '/');
      expect(
        testBundler.generateImports(testDirectory, [forwardSlashAbsolute]),
        r"import 'example_test.dart' as example_test$;",
      );

      // `.\`-prefixed relative path.
      final dotSlashRelative =
          '.${fs.path.separator}'
          '${fs.path.join('patrol_test', 'example_test.dart')}';
      expect(
        testBundler.generateImports(testDirectory, [dotSlashRelative]),
        r"import 'example_test.dart' as example_test$;",
      );
    });

    test(
      'generates relative import when target is outside the test directory',
      () {
        // given
        // The target lives in `integration_test/` while the configured test
        // directory is `patrol_test/`. See:
        // https://github.com/leancodepl/patrol/issues/3101
        final tests = [
          fs.path.join(
            platform.home,
            'awesome_app',
            'integration_test',
            'example_test.dart',
          ),
        ];

        // when
        final imports = testBundler.generateImports(testDirectory, tests);

        // then
        expect(
          imports,
          "import '../integration_test/example_test.dart' "
          r'as integration_test__example_test$;',
        );
      },
    );

    test('generates groups when target is outside the test directory', () {
      // given
      final tests = [
        fs.path.join(
          platform.home,
          'awesome_app',
          'integration_test',
          'example_test.dart',
        ),
      ];

      // when
      final groupsCode = testBundler.generateGroupsCode(testDirectory, tests);

      // then
      expect(
        groupsCode,
        "group('integration_test.example_test', "
        r'integration_test__example_test$.main);',
      );
    });

    test('sanitizes invalid identifier characters in import aliases', () {
      // given
      // Hyphens (and any other non-identifier characters) in the path must not
      // leak into the generated Dart alias, otherwise the bundle won't compile.
      // See https://github.com/leancodepl/patrol/issues/3101
      final tests = [
        fs.path.join('patrol_test', 'my-feature', 'some-test.dart'),
      ];

      // when
      final imports = testBundler.generateImports(testDirectory, tests);

      // then
      expect(
        imports,
        r"import 'my-feature/some-test.dart' as my_feature__some_test$;",
      );
    });

    test(
      'escapes import aliases that clash with Dart keywords or bundle names',
      () {
        // given
        // A test file named after a keyword, or after a name or type the
        // generated bundle uses (`main.dart` or `Future.dart` with
        // `test_file_suffix: .dart`), must not break the bundle. Group names
        // stay unchanged.
        // See https://github.com/leancodepl/patrol/issues/2222
        final tests = [
          fs.path.join('patrol_test', 'main.dart'),
          fs.path.join('patrol_test', 'class.dart'),
          fs.path.join('patrol_test', 'test.dart'),
          fs.path.join('patrol_test', 'Future.dart'),
          fs.path.join('patrol_test', 'Completer.dart'),
          fs.path.join('patrol_test', 'String.dart'),
          fs.path.join('patrol_test', 'flows', 'main.dart'),
        ];

        // when
        final imports = testBundler.generateImports(testDirectory, tests);
        final groupsCode = testBundler.generateGroupsCode(testDirectory, tests);

        // then
        expect(imports, r'''
import 'main.dart' as main$;
import 'class.dart' as class$;
import 'test.dart' as test$;
import 'Future.dart' as Future$;
import 'Completer.dart' as Completer$;
import 'String.dart' as String$;
import 'flows/main.dart' as flows__main$;''');
        expect(groupsCode, r'''
group('main', main$.main);
group('class', class$.main);
group('test', test$.main);
group('Future', Future$.main);
group('Completer', Completer$.main);
group('String', String$.main);
group('flows.main', flows__main$.main);''');
      },
    );

    test('generates groups from relative paths', () {
      // given
      final tests = [
        fs.path.join('patrol_test', 'example_test.dart'),
        fs.path.join('patrol_test', 'example/example_test.dart'),
      ];

      // when
      final groupsCode = testBundler.generateGroupsCode(testDirectory, tests);

      /// then
      expect(groupsCode, r'''
group('example_test', example_test$.main);
group('example.example_test', example__example_test$.main);''');
    });

    test('generates groups from absolute paths', () {
      // given
      final tests = [
        fs.path.join(
          platform.home,
          'awesome_app',
          'patrol_test',
          'example_test.dart',
        ),
        fs.path.join(
          platform.home,
          'awesome_app',
          'patrol_test',
          'example/example_test.dart',
        ),
      ];

      // when
      final groupsCode = testBundler.generateGroupsCode(testDirectory, tests);

      /// then
      expect(groupsCode, r'''
group('example_test', example_test$.main);
group('example.example_test', example__example_test$.main);''');
    });

    test('uses correct test directory', () {
      // given
      final defaultTestBundler = TestBundler(
        projectRoot: fs.directory(fs.path.join(platform.home, 'awesome_app')),
        logger: MockLogger(),
      );

      // when
      final bundledTestFilePath = defaultTestBundler.getBundledTestFile(
        testDirectory,
      );

      // then
      expect(
        bundledTestFilePath.path,
        contains('$testDirectory${fs.path.separator}test_bundle.dart'),
      );
    });

    test('uses project root for web test bundle', () {
      // given
      final defaultTestBundler = TestBundler(
        projectRoot: fs.directory(fs.path.join(platform.home, 'awesome_app')),
        logger: MockLogger(),
      );

      // when
      final bundledTestFilePath = defaultTestBundler.getBundledTestFile(
        testDirectory,
        web: true,
      );

      // then
      expect(bundledTestFilePath.path, endsWith('test_bundle.dart'));
      expect(
        bundledTestFilePath.path,
        isNot(contains('$testDirectory${fs.path.separator}test_bundle.dart')),
      );
    });

    test('generates web imports with test directory prefix', () {
      // given
      final tests = [
        fs.path.join('patrol_test', 'web', 'my_test.dart'),
        fs.path.join('patrol_test', 'example', 'example_test.dart'),
      ];

      // when
      final imports = testBundler.generateImports(
        testDirectory,
        tests,
        web: true,
      );

      /// then
      expect(imports, r'''
import 'patrol_test/web/my_test.dart' as web__my_test$;
import 'patrol_test/example/example_test.dart' as example__example_test$;''');
    });

    test('generates web groups with test directory prefix', () {
      // given
      final tests = [
        fs.path.join('patrol_test', 'web', 'my_test.dart'),
        fs.path.join('patrol_test', 'example', 'example_test.dart'),
      ];

      // when
      final groupsCode = testBundler.generateGroupsCode(testDirectory, tests);

      /// then
      expect(groupsCode, r'''
group('web.my_test', web__my_test$.main);
group('example.example_test', example__example_test$.main);''');
    });

    test('deletes proxy entrypoint and directory when empty', () {
      // given
      testBundler.ensureEntrypoint(testDirectory);
      final proxyFile = testBundler.getEntrypointFile(testDirectory);

      // when
      testBundler.deleteEntrypointProxy(testDirectory);

      // then
      expect(proxyFile.existsSync(), isFalse);
      expect(proxyFile.parent.existsSync(), isFalse);
    });

    test('keeps proxy directory when it contains other files', () {
      // given
      testBundler.ensureEntrypoint(testDirectory);
      final proxyFile = testBundler.getEntrypointFile(testDirectory);
      final siblingFile = fs.file(
        fs.path.join(proxyFile.parent.path, 'keep.txt'),
      )..writeAsStringSync('keep');

      // when
      testBundler.deleteEntrypointProxy(testDirectory);

      // then
      expect(proxyFile.existsSync(), isFalse);
      expect(siblingFile.existsSync(), isTrue);
      expect(proxyFile.parent.existsSync(), isTrue);
    });

    test('creates proxy entrypoint under integration_test', () {
      // given
      fs.directory('integration_test').createSync();

      // when
      testBundler.ensureEntrypoint(testDirectory);
      final proxyFile = testBundler.getEntrypointFile(testDirectory);

      // then
      expect(proxyFile.path, contains('integration_test'));
      expect(proxyFile.path, endsWith('patrol_test_bundle.dart'));
      expect(proxyFile.existsSync(), isTrue);
    });

    test('generates test bundle main that takes entrypoint args', () {
      // given
      final tests = [fs.path.join('patrol_test', 'example_test.dart')];

      // when
      testBundler.createTestBundle(testDirectory, tests, null, null);
      final contents = testBundler
          .getBundledTestFile(testDirectory)
          .readAsStringSync();

      // then
      expect(
        contents,
        contains('Future<void> main([List<String> args = const []]) async {'),
      );
      expect(contents, contains('..entrypointArgs = args;'));
    });

    test('generates develop test bundle main that takes entrypoint args', () {
      // given
      final testFile = fs.path.join('patrol_test', 'example_test.dart');

      // when
      testBundler.createDevelopTestBundle(testDirectory, testFile);
      final contents = testBundler
          .getBundledTestFile(testDirectory)
          .readAsStringSync();

      // then
      expect(
        contents,
        contains('Future<void> main([List<String> args = const []]) async {'),
      );
      expect(contents, contains('..entrypointArgs = args'));
    });

    test('creates proxy entrypoint that forwards entrypoint args', () {
      // given
      fs.directory('integration_test').createSync();

      // when
      testBundler.ensureEntrypoint(testDirectory);
      final contents = testBundler
          .getEntrypointFile(testDirectory)
          .readAsStringSync();

      // then
      expect(
        contents,
        contains('Future<void> main([List<String> args = const []]) async {'),
      );
      expect(
        contents,
        contains('final dynamic Function(List<String>) main => main(args),'),
      );
      expect(contents, contains('final dynamic Function() main => main(),'));
      expect(
        contents,
        contains(
          'if (entrypoint is! dynamic Function(List<String>) && '
          'args.isNotEmpty) {',
        ),
      );
      expect(contents, contains(r'read them with \$.entrypointArgs.'));
    });

    test('does not create proxy for recognized test directory', () {
      // given
      const recognizedDir = 'integration_test';
      fs.directory(recognizedDir).createSync();

      // when
      testBundler.ensureEntrypoint(recognizedDir);
      final entrypoint = testBundler.getEntrypointFile(recognizedDir);

      // then
      expect(
        entrypoint.path,
        endsWith('$recognizedDir${fs.path.separator}test_bundle.dart'),
      );
      expect(
        fs
            .file(fs.path.join(recognizedDir, 'patrol_test_bundle.dart'))
            .existsSync(),
        isFalse,
      );
    });
  });
}
