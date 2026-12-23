import 'package:patrol_cli/src/report/junit_report_renderer.dart';
import 'package:patrol_cli/src/report/report_model.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

void main() {
  ReportTest testCase({
    String name = 'signs in',
    String? filePath = 'patrol_test/auth/login_test.dart',
    ReportTestStatus status = ReportTestStatus.passed,
    Duration? duration = const Duration(seconds: 3),
    String? error,
    String? videoPath,
  }) =>
      ReportTest(
          name: name,
          filePath: filePath,
          startedAt: DateTime.utc(2026, 8, 17, 12),
          status: status,
        )
        ..duration = duration
        ..error = error
        ..videoPath = videoPath;

  /// Renders the report and parses it, so every test checks that it is valid.
  XmlElement render(
    List<ReportTest> tests, {
    String? failure,
    List<String> errors = const [],
    Duration duration = const Duration(seconds: 65),
  }) => XmlDocument.parse(
    const JUnitReportRenderer().render(
      ReportRun(
        tests: tests,
        platform: 'Android',
        deviceName: 'Pixel 9',
        deviceId: 'emulator-5554',
        buildMode: 'debug',
        startedAt: DateTime.utc(2026, 8, 17, 12, 0, 0, 123, 456),
        duration: duration,
        cliVersion: '4.10.0',
        failure: failure,
        errors: errors,
      ),
      rootPath: '/project',
    ),
  ).rootElement;

  XmlElement singleCase(XmlElement report) =>
      report.findAllElements('testcase').single;

  Map<String, String> attributes(XmlElement element) => {
    for (final attribute in element.attributes)
      attribute.name.local: attribute.value,
  };

  group('JUnitReportRenderer', () {
    test('groups tests into a suite per file, with counters', () {
      final report = render([
        testCase(),
        testCase(filePath: 'patrol_test/app_test.dart'),
        testCase(name: 'fails', status: ReportTestStatus.failed),
        testCase(
          name: 'crashes',
          status: ReportTestStatus.incomplete,
          duration: null,
        ),
        testCase(
          name: 'is skipped',
          status: ReportTestStatus.skipped,
          duration: null,
        ),
      ]);

      expect(attributes(report), {
        'name': 'patrol',
        'tests': '5',
        'failures': '1',
        'errors': '1',
        'skipped': '1',
        'time': '65.000',
      });
      final suites = report.findElements('testsuite').toList();
      expect(attributes(suites.first), {
        'name': 'patrol_test.auth.login_test',
        'tests': '4',
        'failures': '1',
        'errors': '1',
        'skipped': '1',
        'time': '6.000',
        'timestamp': '2026-08-17T12:00:00.123Z',
        'hostname': 'Pixel 9',
      });
      expect(suites.last.getAttribute('name'), 'patrol_test.app_test');
      expect(suites, hasLength(2));
    });

    test('describes a passed test with its steps and logs', () {
      final step =
          ReportStep(action: 'tap "Sign in"', startedAt: DateTime(2026))
            ..status = ReportStepStatus.passed
            ..duration = const Duration(microseconds: 1234567)
            ..logs.add('token refreshed');
      final test = testCase()
        ..logs.add('launching')
        ..steps.addAll([
          step,
          ReportStep(action: 'tap "Next"', startedAt: DateTime(2026)),
        ]);

      final element = singleCase(render([test]));

      expect(attributes(element), {
        'classname': 'patrol_test.auth.login_test',
        'name': 'signs in',
        'file': 'patrol_test/auth/login_test.dart',
        'time': '3.000',
      });
      expect(
        element.findElements('system-out').single.innerText,
        'launching\n'
        '1. [passed] tap "Sign in" (1.235s)\n'
        '   token refreshed\n'
        '2. [running] tap "Next"',
      );
    });

    test('puts a one-line summary and the whole exception on a failure', () {
      const exception =
          '══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞══\n'
          'The following TestFailure was thrown running a test:\n'
          'Expected: exactly one\n'
          '  Actual: none\n'
          '\n'
          '#0      fail (expect.dart:149:31)';

      final failure = singleCase(
        render([
          testCase(
            status: ReportTestStatus.failed,
            error: '\x1B[31m$exception\x1B[0m',
          ),
        ]),
      ).findElements('failure').single;

      expect(
        failure.getAttribute('message'),
        'Expected: exactly one Actual: none',
      );
      expect(failure.innerText, exception);
    });

    test('shortens a long failure message', () {
      final failure = singleCase(
        render([testCase(status: ReportTestStatus.failed, error: 'x' * 500)]),
      ).findElements('failure').single;

      expect(failure.getAttribute('message'), hasLength(200));
      expect(failure.innerText, hasLength(500));
    });

    test('marks skipped and unfinished tests', () {
      final skipped = render([
        testCase(status: ReportTestStatus.skipped, filePath: null),
      ]);
      expect(singleCase(skipped).findElements('skipped'), hasLength(1));
      expect(
        singleCase(skipped).getAttribute('classname'),
        'patrol.unknown_file',
      );
      expect(singleCase(skipped).getAttribute('file'), isNull);

      final unfinished = render([
        testCase(status: ReportTestStatus.incomplete, duration: null),
      ]);
      expect(singleCase(unfinished).getAttribute('time'), '0.000');
      expect(
        singleCase(unfinished).findElements('error').single.innerText,
        contains('did not finish'),
      );
    });

    test('adds a red test case when the run failed without a failing test', () {
      final report = render(
        [testCase()],
        failure: 'Gradle test execution failed with code 1',
        errors: ['no space left'],
      );

      expect(report.getAttribute('tests'), '2');
      expect(report.getAttribute('errors'), '1');
      final error = report.findAllElements('error').single;
      expect(
        error.innerText,
        'Gradle test execution failed with code 1\nno space left',
      );
      expect(error.parentElement!.getAttribute('classname'), 'patrol.run');
    });

    test('links a video relative to the project', () {
      String video(String videoPath) => singleCase(
        render([testCase(videoPath: videoPath)]),
      ).findAllElements('property').single.getAttribute('value')!;

      expect(
        video('/project/patrol_test/videos/a.mp4'),
        'patrol_test/videos/a.mp4',
      );
      expect(video('/elsewhere/a.mp4'), '/elsewhere/a.mp4');
    }, testOn: '!windows');

    test('survives markup, control characters and line breaks', () {
      const nasty = '<a href="x">\'&amp;\' ]]> \u0000\uFFFE\n\tend';
      const legal = '<a href="x">\'&amp;\' ]]> \uFFFD\uFFFD\n\tend';

      final element = singleCase(
        render([
          testCase(name: nasty, status: ReportTestStatus.failed, error: nasty),
        ]),
      );

      expect(element.getAttribute('name'), legal);
      expect(element.findElements('failure').single.innerText, legal);
    });

    test('renders an empty run', () {
      final report = render([], duration: const Duration(hours: 1));

      expect(report.childElements, isEmpty);
      expect(report.getAttribute('tests'), '0');
      expect(report.getAttribute('time'), '3600.000');
    });
  });
}
