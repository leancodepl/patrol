import 'dart:async';

import 'package:file/memory.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/base/constants.dart' as constants;
import 'package:patrol_cli/src/runner/bare_target.dart';
import 'package:patrol_cli/src/runner/patrol_command_runner.dart';
import 'package:platform/testing.dart';
import 'package:test/test.dart';

import '../ios/ios_test_backend_test.dart';
import '../src/mocks.dart';

void main() {
  late MockLogger logger;
  late PatrolCommandRunner runner;

  setUp(() {
    logger = MockLogger();
    final pubUpdater = MockPubUpdater();
    when(
      () => pubUpdater.getLatestVersion(any()),
    ).thenAnswer((_) async => constants.version);
    runner = PatrolCommandRunner(
      platform: TestNativePlatform(environment: {}),
      processManager: FakeProcessManager(),
      pubUpdater: pubUpdater,
      fs: MemoryFileSystem.test(),
      analytics: MockAnalytics(),
      logger: logger,
      isCI: false,
    );
  });

  List<String> mark(List<String> args) =>
      markBareTargets(args, runner.argParser);

  group('markBareTargets', () {
    test('replaces a -t that ends the arguments', () {
      expect(mark(['test', '-t']), ['test', '--pick-targets']);
    });

    test('replaces a -t followed by another option', () {
      expect(mark(['test', '-t', '--device', 'emulator-5554']), [
        'test',
        '--device',
        'emulator-5554',
        '--pick-targets',
      ]);
    });

    test('replaces --target and --targets given no value', () {
      expect(mark(['test', '--target']), ['test', '--pick-targets']);
      expect(mark(['test', '--targets', '-v']), [
        'test',
        '-v',
        '--pick-targets',
      ]);
    });

    test('keeps a -t given a test file', () {
      final args = ['test', '-t', 'patrol_test/app_test.dart', '-d', 'x'];

      expect(mark(args), args);
    });

    test('keeps the targets given a value next to one that has none', () {
      expect(mark(['test', '-t', 'patrol_test/app_test.dart', '-t']), [
        'test',
        '-t',
        'patrol_test/app_test.dart',
        '--pick-targets',
      ]);
    });

    test('finds the command after global options', () {
      expect(mark(['--flutter-command', 'fvm flutter', 'test', '-t']), [
        '--flutter-command',
        'fvm flutter',
        'test',
        '--pick-targets',
      ]);
    });

    test('keeps a -t that is the value of another option', () {
      final args = ['test', '--flavor', '-t'];

      expect(mark(args), args);
    });

    test('keeps the -t of build and develop', () {
      for (final args in [
        ['build', 'android', '-t'],
        ['develop', '-t'],
        ['develop', '-t', '--device', 'emulator-5554'],
      ]) {
        expect(mark(args), args);
      }
    });

    test('parses into the hidden flag and no target', () {
      final command = runner
          .parse(mark(['test', '-t', '--device', 'x']))
          .command;

      expect(command?['pick-targets'], isTrue);
      expect(command?['target'], isEmpty);
      expect(command?['device'], ['x']);
    });
  });

  test('patrol test reads a bare -t before it parses the arguments', () async {
    final printed = StringBuffer();

    final exitCode = await runZoned(
      () => runner.run(['test', '--help', '-t']),
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => printed.writeln(line),
      ),
    );

    expect(exitCode, 0);
    verifyNever(() => logger.err(any()));
    expect(
      printed.toString().replaceAll(RegExp(r'\s+'), ' '),
      contains(
        'Without a value, opens a tree of the test files to choose from in a '
        'terminal.',
      ),
    );
  });
}
