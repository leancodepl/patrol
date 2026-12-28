import 'package:patrol_cli/src/report/report_collector.dart';
import 'package:patrol_cli/src/report/report_model.dart';
import 'package:patrol_log/patrol_log.dart';
import 'package:test/test.dart';

void main() {
  final start = DateTime(2026, 8, 17, 12);

  DateTime at(int milliseconds) =>
      start.add(Duration(milliseconds: milliseconds));

  ReportCollector collector({
    String testFileSuffix = '_test.dart',
    Map<String, String> testFilePaths = const {},
    bool interleaved = false,
    bool mayRetry = false,
  }) => ReportCollector(
    testDirectory: 'integration_test',
    testFileSuffix: testFileSuffix,
    testFilePaths: testFilePaths,
    interleaved: interleaved,
    mayRetry: mayRetry,
  );

  TestEntry testEntry(String name, TestEntryStatus status, [int time = 0]) =>
      TestEntry(name: name, status: status, timestamp: at(time));

  group('ReportCollector', () {
    test('collects a passing test with its steps and duration', () {
      final sut = collector()
        ..handleEntry(
          TestEntry(
            name: 'app_test signs in',
            status: TestEntryStatus.start,
            timestamp: at(0),
          ),
        )
        ..handleEntry(
          StepEntry(
            action: 'Tap on "Sign in"',
            status: StepEntryStatus.start,
            timestamp: at(100),
          ),
        )
        ..handleEntry(
          StepEntry(
            action: 'Tap on "Sign in"',
            status: StepEntryStatus.success,
            timestamp: at(700),
          ),
        )
        ..handleEntry(
          TestEntry(
            name: 'app_test signs in',
            status: TestEntryStatus.success,
            timestamp: at(2500),
          ),
        );

      final run = _build(sut);
      expect(run.tests, hasLength(1));

      final test = run.tests.single;
      expect(test.name, 'signs in');
      expect(test.filePath, 'integration_test/app_test.dart');
      expect(test.status, ReportTestStatus.passed);
      expect(test.duration, const Duration(milliseconds: 2500));
      expect(test.steps, hasLength(1));
      expect(test.steps.single.status, ReportStepStatus.passed);
      expect(test.steps.single.duration, const Duration(milliseconds: 600));
      expect(run.passedCount, 1);
      expect(run.isSuccessful, isTrue);
    });

    test('collects the exception and the failing step of a failing test', () {
      final sut = collector()
        ..handleEntry(
          TestEntry(
            name: 'app_test signs in',
            status: TestEntryStatus.start,
            timestamp: at(0),
          ),
        )
        ..handleEntry(
          StepEntry(
            action: 'Wait until "Home" is visible',
            status: StepEntryStatus.start,
            timestamp: at(100),
          ),
        )
        ..handleEntry(
          StepEntry(
            action: 'Wait until "Home" is visible',
            status: StepEntryStatus.failure,
            timestamp: at(900),
          ),
        )
        ..handleEntry(
          TestEntry(
            name: 'app_test signs in',
            status: TestEntryStatus.failure,
            error: '  Expected: exactly one matching candidate\n',
            timestamp: at(1000),
          ),
        );

      final test = _build(sut).tests.single;
      expect(test.status, ReportTestStatus.failed);
      expect(test.error, 'Expected: exactly one matching candidate');
      expect(test.steps.single.status, ReportStepStatus.failed);
      expect(_build(sut).isSuccessful, isFalse);
    });

    test('leaves a test that never finished as incomplete', () {
      final sut = collector()
        ..handleEntry(
          TestEntry(
            name: 'app_test crashes',
            status: TestEntryStatus.start,
            timestamp: at(0),
          ),
        )
        ..handleEntry(
          StepEntry(
            action: 'Tap on "Boom"',
            status: StepEntryStatus.start,
            timestamp: at(50),
          ),
        );

      final test = _build(sut, failure: 'the app crashed').tests.single;
      expect(test.status, ReportTestStatus.incomplete);
      expect(test.duration, isNull);
      expect(test.steps.single.status, ReportStepStatus.running);
      expect(test.steps.single.duration, isNull);
    });

    test('keeps logs in order, under the step they followed', () {
      final sut = collector()
        ..handleEntry(
          TestEntry(
            name: 'app_test logs',
            status: TestEntryStatus.start,
            timestamp: at(0),
          ),
        )
        ..handleEntry(LogEntry(message: 'before any step', timestamp: at(10)))
        ..handleEntry(
          StepEntry(
            action: 'Tap on "Next"',
            status: StepEntryStatus.start,
            timestamp: at(20),
          ),
        )
        ..handleEntry(LogEntry(message: 'inside the step', timestamp: at(30)))
        ..handleEntry(
          StepEntry(
            action: 'Tap on "Next"',
            status: StepEntryStatus.success,
            timestamp: at(40),
          ),
        )
        ..handleEntry(LogEntry(message: 'after the step', timestamp: at(45)))
        ..handleEntry(
          TestEntry(
            name: 'app_test logs',
            status: TestEntryStatus.success,
            timestamp: at(50),
          ),
        );

      final test = _build(sut).tests.single;
      expect(test.logs, ['before any step']);
      expect(test.steps.single.logs, ['inside the step', 'after the step']);
    });

    test('records skipped tests without a finish entry', () {
      final sut = collector()
        ..handleEntry(
          TestEntry(
            name: 'app_test is skipped',
            status: TestEntryStatus.skip,
            timestamp: at(0),
          ),
        );

      final run = _build(sut);
      expect(run.tests.single.status, ReportTestStatus.skipped);
      expect(run.skippedCount, 1);
      expect(run.isSuccessful, isTrue);
    });

    test('counts only the last attempt of a retried test', () {
      // Playwright retries a test that timed out, which logs no finish entry.
      final sut = collector(mayRetry: true)
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.start))
        ..handleEntry(StepEntry(action: 'tap', status: StepEntryStatus.start))
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.start, 100))
        ..handleEntry(
          testEntry('app_test loads', TestEntryStatus.success, 150),
        );

      final run = _build(sut, failure: 'another test failed');
      expect(run.tests.single.status, ReportTestStatus.passed);
      expect(run.tests.single.duration, const Duration(milliseconds: 50));
      expect(run.tests.single.steps, isEmpty);
      expect(run.warnings.single, contains('was retried'));
    });

    test('passes a test that failed before its last attempt passed', () {
      final sut = collector(mayRetry: true)
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.start))
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.failure, 10))
        ..handleEntry(ErrorEntry(message: 'first error'))
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.start, 100))
        ..handleEntry(
          testEntry('app_test loads', TestEntryStatus.success, 150),
        );

      final run = _build(sut);
      expect(run.tests.single.status, ReportTestStatus.passed);
      expect(run.tests.single.error, isNull);
      expect(run.isSuccessful, isTrue);
      expect(run.warnings.single, '"loads" failed and was retried.');
    });

    test('counts a test once when all its attempts failed', () {
      final sut = collector(mayRetry: true);
      for (final attempt in [1, 2, 3]) {
        sut
          ..handleEntry(testEntry('app_test loads', TestEntryStatus.start))
          ..handleEntry(testEntry('app_test loads', TestEntryStatus.failure))
          ..handleEntry(ErrorEntry(message: 'error $attempt'));
      }

      final run = _build(sut, failure: 'Playwright exited with code 1');
      expect(run.failedCount, 1);
      expect(run.tests.single.error, 'error 3');
      expect(run.warnings, hasLength(2));
    });

    test('keeps late errors of a retried attempt off its next attempt', () {
      final sut = collector(interleaved: true, mayRetry: true)
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.start))
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.failure))
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.start))
        ..handleEntry(ErrorEntry(message: 'late error'))
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.success));

      final run = _build(sut);
      expect(run.tests.single.error, isNull);
      expect(run.errors, ['late error']);
    });

    test('counts a test once when its setUp failed before the retry', () {
      // The body never ran, so there is no start entry.
      final sut = collector(mayRetry: true)
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.failure))
        ..handleEntry(ErrorEntry(message: 'setUp failed'))
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.failure))
        ..handleEntry(ErrorEntry(message: 'setUp failed again'));

      final run = _build(sut, failure: 'Playwright exited with code 1');
      expect(run.tests.single.error, 'setUp failed again');
      expect(run.warnings.single, '"loads" failed and was retried.');
    });

    test('keeps both tests with the same name when nothing is retried', () {
      final sut = collector()
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.start))
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.failure))
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.start))
        ..handleEntry(testEntry('app_test loads', TestEntryStatus.success));

      final run = _build(sut, failure: 'Gradle exited with code 1');
      expect(run.tests.map((test) => test.status), [
        ReportTestStatus.failed,
        ReportTestStatus.passed,
      ]);
      expect(run.warnings, isEmpty);
    });

    test('passes a test whose end was not logged when the run passed', () {
      final sut = collector()
        ..handleEntry(testEntry('app_test last', TestEntryStatus.start));

      final run = _build(sut);
      expect(run.tests.single.status, ReportTestStatus.passed);
      expect(run.tests.single.duration, isNull);
      expect(run.isSuccessful, isTrue);
      expect(run.warnings.single, contains('was not logged'));
    });

    test('gives overlapping steps their own results', () {
      final sut = collector()
        ..handleEntry(testEntry('app_test dialog', TestEntryStatus.start));
      for (final (action, status, time) in [
        ('acceptNextDialog', StepEntryStatus.start, 0),
        ('tap', StepEntryStatus.start, 10),
        ('acceptNextDialog', StepEntryStatus.success, 20),
        ('tap', StepEntryStatus.failure, 50),
      ]) {
        sut.handleEntry(
          StepEntry(action: action, status: status, timestamp: at(time)),
        );
      }

      final steps = _build(sut).tests.single.steps;
      expect(steps.map((step) => step.status), [
        ReportStepStatus.passed,
        ReportStepStatus.failed,
      ]);
      expect(steps.map((step) => step.duration!.inMilliseconds), [20, 40]);
    });

    test('keeps names logged without a file prefix intact', () {
      final sut = collector()
        ..handleEntry(
          TestEntry(
            name: 'signs the user in',
            status: TestEntryStatus.skip,
            timestamp: at(0),
          ),
        );

      final test = _build(sut).tests.single;
      expect(test.name, 'signs the user in');
      expect(test.filePath, isNull);
    });

    test('resolves nested file prefixes against the test directory', () {
      final sut = collector()
        ..handleEntry(
          TestEntry(
            name: 'permissions.location_test asks for location',
            status: TestEntryStatus.skip,
            timestamp: at(0),
          ),
        );

      final test = _build(sut).tests.single;
      expect(test.name, 'asks for location');
      expect(test.filePath, 'integration_test/permissions/location_test.dart');
    });

    test('shows the real path of a file whose name the prefix changed', () {
      final sut =
          collector(
            testFilePaths: {
              'my_feature.login_test':
                  'integration_test/my-feature/login_test.dart',
            },
          )..handleEntry(
            testEntry('my_feature.login_test opens', TestEntryStatus.skip),
          );

      final test = _build(sut).tests.single;
      expect(test.name, 'opens');
      expect(test.filePath, 'integration_test/my-feature/login_test.dart');
    });

    test('attaches a video registered after the test finished', () {
      final sut = collector()
        ..handleEntry(
          TestEntry(
            name: 'app_test signs in',
            status: TestEntryStatus.start,
            timestamp: at(0),
          ),
        )
        ..handleEntry(
          TestEntry(
            name: 'app_test signs in',
            status: TestEntryStatus.success,
            timestamp: at(100),
          ),
        )
        ..registerVideo(
          testName: 'app_test signs in',
          videoPath: '/project/integration_test/videos/signs_in.mp4',
        );

      expect(
        _build(sut).tests.single.videoPath,
        '/project/integration_test/videos/signs_in.mp4',
      );
    });

    test('stitches per-line failure details onto the failed test', () {
      // On mobile, patrol logs the failure without an error and then sends the
      // exception one ErrorEntry per line.
      final sut = collector()
        ..handleEntry(
          TestEntry(
            name: 'app_test signs in',
            status: TestEntryStatus.start,
            timestamp: at(0),
          ),
        )
        ..handleEntry(
          TestEntry(
            name: 'app_test signs in',
            status: TestEntryStatus.failure,
            timestamp: at(100),
          ),
        )
        ..handleEntry(ErrorEntry(message: 'Expected: one candidate'))
        ..handleEntry(ErrorEntry(message: '  Actual: none'))
        ..handleEntry(ErrorEntry(message: '#0      fail (expect.dart:149:31)'));

      final run = _build(sut);
      expect(
        run.tests.single.error,
        'Expected: one candidate\n  Actual: none\n'
        '#0      fail (expect.dart:149:31)',
      );
      // They belong to the test, not to the run.
      expect(run.errors, isEmpty);
    });

    test('does not duplicate an exception the entry already carried', () {
      // `patrol` sends the exception separately (covered above), but an entry
      // that carries it must not get it twice.
      final sut = collector()
        ..handleEntry(
          TestEntry(
            name: 'app_test signs in',
            status: TestEntryStatus.start,
            timestamp: at(0),
          ),
        )
        ..handleEntry(
          TestEntry(
            name: 'app_test signs in',
            status: TestEntryStatus.failure,
            error: 'Expected: one candidate',
            timestamp: at(100),
          ),
        )
        ..handleEntry(ErrorEntry(message: 'Expected: one candidate'));

      final run = _build(sut);
      expect(run.tests.single.error, 'Expected: one candidate');
      expect(run.errors, ['Expected: one candidate']);
    });

    test('stops stitching failure details at the next test', () {
      final sut = collector()
        ..handleEntry(
          TestEntry(
            name: 'app_test first',
            status: TestEntryStatus.start,
            timestamp: at(0),
          ),
        )
        ..handleEntry(
          TestEntry(
            name: 'app_test first',
            status: TestEntryStatus.failure,
            timestamp: at(100),
          ),
        )
        ..handleEntry(ErrorEntry(message: 'boom'))
        ..handleEntry(
          TestEntry(
            name: 'app_test second',
            status: TestEntryStatus.start,
            timestamp: at(200),
          ),
        )
        ..handleEntry(ErrorEntry(message: 'unrelated'));

      final run = _build(sut);
      expect(run.tests.first.error, 'boom');
      expect(run.tests.last.error, isNull);
      expect(run.errors, ['unrelated']);
    });

    test('reports a result whose start entry got lost', () {
      final sut = collector()
        ..handleEntry(testEntry('app_test works', TestEntryStatus.success))
        ..handleEntry(testEntry('app_test crashes', TestEntryStatus.failure))
        ..handleEntry(ErrorEntry(message: 'boom'))
        ..handleEntry(ErrorEntry(message: '#0      main'));

      final run = _build(sut);
      expect(run.tests.first.status, ReportTestStatus.passed);
      expect(run.tests.first.duration, isNull);
      expect(run.tests.last.status, ReportTestStatus.failed);
      expect(run.tests.last.error, 'boom\n#0      main');
      expect(run.isSuccessful, isFalse);
    });

    test('is not successful when the test process failed without tests', () {
      final run = _build(collector(), failure: 'Gradle failed');

      expect(run.failure, 'Gradle failed');
      expect(run.isSuccessful, isFalse);
    });

    test('drops the process failure a failing test already explains', () {
      final sut = collector()
        ..handleEntry(testEntry('app_test a', TestEntryStatus.start))
        ..handleEntry(testEntry('app_test a', TestEntryStatus.failure, 10));

      expect(_build(sut, failure: 'Gradle failed').failure, isNull);
    });

    test('keeps a dotted first word that is not a file prefix', () {
      final sut = collector()
        ..handleEntry(testEntry('example.com opens', TestEntryStatus.skip));

      final test = _build(sut).tests.single;
      expect(test.name, 'example.com opens');
      expect(test.filePath, isNull);
    });

    for (final (suffix, name, expectedName, expectedPath) in [
      ('_e2e.dart', 'login_e2e opens', 'opens', 'login_e2e.dart'),
      ('_e2e.dart', 'auth.login_e2e opens', 'opens', 'auth/login_e2e.dart'),
      ('.patrol.dart', 'login_patrol opens', 'opens', 'login.patrol.dart'),
      // Nothing tells a file prefix apart from the description's first word.
      ('.dart', 'login opens', 'login opens', null),
    ]) {
      test('splits "$name" for the $suffix suffix', () {
        final sut = collector(testFileSuffix: suffix)
          ..handleEntry(testEntry(name, TestEntryStatus.skip));

        final test = _build(sut).tests.single;
        expect(test.name, expectedName);
        expect(
          test.filePath,
          expectedPath == null ? null : 'integration_test/$expectedPath',
        );
      });
    }

    group('with the same description in two files', () {
      test('attaches each video to its own test, in any order', () {
        final sut = collector();
        for (final name in ['a_test opens', 'b_test opens']) {
          sut
            ..handleEntry(testEntry(name, TestEntryStatus.start))
            ..handleEntry(testEntry(name, TestEntryStatus.success, 10));
        }
        sut
          ..registerVideo(testName: 'b_test opens', videoPath: '/b.mp4')
          ..registerVideo(testName: 'a_test opens', videoPath: '/a.mp4')
          ..registerVideo(testName: 'a_test opens', videoPath: '/again.mp4')
          ..registerVideo(testName: 'c_test opens', videoPath: '/c.mp4');

        expect(_build(sut).tests.map((test) => test.videoPath), [
          '/a.mp4',
          '/b.mp4',
        ]);
      });

      test('closes the right test when they overlap', () {
        final sut = collector()
          ..handleEntry(testEntry('a_test opens', TestEntryStatus.start))
          ..handleEntry(testEntry('b_test opens', TestEntryStatus.start))
          ..handleEntry(testEntry('b_test opens', TestEntryStatus.failure, 10))
          ..handleEntry(testEntry('a_test opens', TestEntryStatus.success, 20));

        expect(_build(sut).tests.map((test) => test.status), [
          ReportTestStatus.passed,
          ReportTestStatus.failed,
        ]);
      });
    });

    test('closes a test whose finish entry has a longer file prefix', () {
      final sut = collector()
        ..handleEntry(testEntry('app_test opens', TestEntryStatus.start))
        ..handleEntry(
          testEntry('patrol_test.app_test opens', TestEntryStatus.success, 10),
        );

      expect(_build(sut).tests.single.status, ReportTestStatus.passed);
    });

    test('leaves steps and logs out of interleaved runs', () {
      final sut = collector(interleaved: true)
        ..handleEntry(testEntry('a_test opens', TestEntryStatus.start))
        ..handleEntry(testEntry('b_test opens', TestEntryStatus.start))
        ..handleEntry(StepEntry(action: 'tap', status: StepEntryStatus.start))
        ..handleEntry(LogEntry(message: 'whose is it?'))
        ..handleEntry(testEntry('a_test opens', TestEntryStatus.failure, 10))
        ..handleEntry(ErrorEntry(message: 'line 1'))
        // Another worker moves on while the exception is still arriving.
        ..handleEntry(testEntry('b_test opens', TestEntryStatus.success, 20))
        ..handleEntry(ErrorEntry(message: 'line 2'));

      final run = _build(sut);
      expect(run.tests.first.error, 'line 1\nline 2');
      for (final test in run.tests) {
        expect(test.steps, isEmpty);
        expect(test.logs, isEmpty);
      }
      expect(run.warnings.single, contains('several workers'));
    });

    test('collects run-level errors and warnings', () {
      final sut = collector()
        ..handleEntry(ErrorEntry(message: 'native automation failed'))
        ..handleEntry(WarningEntry(message: 'printLogs is disabled'));

      final run = _build(sut);
      expect(run.errors, ['native automation failed']);
      expect(run.warnings, ['printLogs is disabled']);
    });
  });
}

ReportRun _build(ReportCollector collector, {String? failure}) =>
    collector.build(
      platform: 'Android',
      deviceName: 'Pixel 9',
      deviceId: 'emulator-5554',
      buildMode: 'debug',
      startedAt: DateTime(2026, 8, 17, 12),
      duration: const Duration(seconds: 42),
      cliVersion: '4.7.0',
      failure: failure,
    );
