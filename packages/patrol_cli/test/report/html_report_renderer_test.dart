import 'package:patrol_cli/src/report/html_report_renderer.dart';
import 'package:patrol_cli/src/report/report_model.dart';
import 'package:test/test.dart';

void main() {
  const renderer = HtmlReportRenderer();

  ReportTest testCase({
    String name = 'signs in',
    String? filePath = 'integration_test/app_test.dart',
    ReportTestStatus status = ReportTestStatus.passed,
    Duration? duration = const Duration(seconds: 3),
    String? error,
    String? videoPath,
    List<ReportStep> steps = const [],
  }) {
    final test =
        ReportTest(
            name: name,
            filePath: filePath,
            startedAt: DateTime(2026, 8, 17, 12),
            status: status,
          )
          ..duration = duration
          ..error = error
          ..videoPath = videoPath;
    test.steps.addAll(steps);
    return test;
  }

  ReportRun run(List<ReportTest> tests, {String? failure}) => ReportRun(
    tests: tests,
    platform: 'iOS',
    deviceName: 'iPhone 17',
    deviceId: 'ABCD-1234',
    buildMode: 'debug',
    startedAt: DateTime(2026, 8, 17, 12),
    duration: const Duration(minutes: 1, seconds: 5),
    cliVersion: '4.7.0',
    appDescription: 'app with entrypoint test_bundle.dart',
    failure: failure,
  );

  group('HtmlReportRenderer', () {
    test('renders a self-contained page with inlined styles and script', () {
      final html = renderer.render(
        run([testCase()]),
        reportPath: '/project/integration_test/reports/patrol_report.html',
      );

      expect(html, startsWith('<!DOCTYPE html>'));
      expect(html, contains('<style>'));
      expect(html, contains('<script>'));
      // Nothing may be fetched from the network.
      expect(html, isNot(contains('src="http')));
      expect(html, isNot(contains('<link rel="stylesheet"')));
    });

    test('shows the verdict, the counters and the device', () {
      final html = renderer.render(
        run([
          testCase(),
          testCase(name: 'signs out', status: ReportTestStatus.failed),
          testCase(name: 'is skipped', status: ReportTestStatus.skipped),
        ]),
        reportPath: '/project/report.html',
      );

      expect(html, contains('1 of 3 tests failed'));
      expect(html, contains('iPhone 17'));
      expect(html, contains('data-status="failed"'));
      expect(html, contains('data-status="skipped"'));
      // One executed test out of two passed.
      expect(html, contains('50%'));
    });

    test('expands failing tests and collapses passing ones', () {
      final html = renderer.render(
        run([
          testCase(status: ReportTestStatus.failed, error: 'boom'),
          testCase(
            name: 'passes',
            steps: [
              ReportStep(action: 'Tap', startedAt: DateTime(2026, 8, 17))
                ..status = ReportStepStatus.passed
                ..duration = const Duration(milliseconds: 400),
            ],
          ),
        ]),
        reportPath: '/project/report.html',
      );

      final failed = html.indexOf('data-status="failed"');
      final passed = html.indexOf('data-status="passed"');
      expect(
        html.substring(failed - 60, failed),
        contains('status-failed is-open'),
      );
      expect(html.substring(passed - 60, passed), isNot(contains('is-open')));
    });

    test('renders steps with their durations and nested logs', () {
      final step =
          ReportStep(
              action: 'Tap on "Sign in"',
              startedAt: DateTime(2026, 8, 17),
            )
            ..status = ReportStepStatus.passed
            ..duration = const Duration(milliseconds: 640);
      step.logs.add('waiting for the app');

      final html = renderer.render(
        run([
          testCase(steps: [step]),
        ]),
        reportPath: '/project/report.html',
      );

      expect(html, contains('Tap on &quot;Sign in&quot;'));
      expect(html, contains('640ms'));
      expect(html, contains('waiting for the app'));
    });

    test('folds the exception and nests it under the failing step', () {
      final failing =
          ReportStep(
              action: 'Wait until "Home" is visible',
              startedAt: DateTime(2026, 8, 17),
            )
            ..status = ReportStepStatus.failed
            ..duration = const Duration(seconds: 5);

      final html = renderer.render(
        run([
          testCase(
            status: ReportTestStatus.failed,
            steps: [failing],
            error:
                'Expected: exactly one matching candidate\n'
                '  Actual: none\n'
                '\n'
                'When the exception was thrown, this was the stack:\n'
                '#0      fail (expect.dart:149:31)\n'
                '#1      _expect (expect.dart:144:3)',
          ),
        ]),
        reportPath: '/project/report.html',
      );

      // Folded, with only a one-line summary showing.
      expect(html, contains('aria-expanded="false"'));
      expect(
        html,
        contains(
          '<span class="exception-summary">Expected: exactly one matching '
          'candidate Actual: none</span>',
        ),
      );
      // Frames are split off the message and counted.
      expect(html, contains('Stack trace · 2 frames'));
      expect(html, contains('class="exception-frames"'));
      // The panel sits inside the failing step's list item.
      final step = html.indexOf('step step-failed');
      final exception = html.indexOf('class="exception"');
      final stepEnd = html.indexOf('</li>', step);
      expect(exception, greaterThan(step));
      expect(exception, lessThan(stepEnd));
    });

    test('strips terminal colors from step actions', () {
      final step =
          ReportStep(
              action: "\x1B[32mscrollTo\x1B[0m widgets with key [<'a'>]",
              startedAt: DateTime(2026, 8, 17),
            )
            ..status = ReportStepStatus.passed
            ..duration = const Duration(milliseconds: 10);

      final html = renderer.render(
        run([
          testCase(steps: [step]),
        ]),
        reportPath: '/project/report.html',
      );

      expect(html, isNot(contains('\x1B')));
      expect(html, contains('scrollTo widgets with key'));
    });

    test('summarizes a Flutter exception by its cause, not its banner', () {
      final html = renderer.render(
        run([
          testCase(
            status: ReportTestStatus.failed,
            error:
                '══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞═════════\n'
                'The following WaitUntilVisibleTimeoutException was thrown running\n'
                'a test:\n'
                'TimeoutException after 0:00:10.000000: Finder "Found 0 widgets\n'
                'with text "Home": []" did not find any visible widgets\n'
                '\n'
                '#0      PatrolTester.waitUntilVisible (patrol_tester.dart:634:15)',
          ),
        ]),
        reportPath: '/project/report.html',
      );

      expect(
        html,
        contains(
          '<span class="exception-summary">TimeoutException after '
          '0:00:10.000000: Finder &quot;Found 0 widgets with text '
          '&quot;Home&quot;: []&quot; did not find any visible widgets</span>',
        ),
      );
    });

    test('places the exception above the steps when no step failed', () {
      final html = renderer.render(
        run([
          testCase(
            status: ReportTestStatus.failed,
            error: 'Expected: true',
            steps: [
              ReportStep(action: 'Tap', startedAt: DateTime(2026, 8, 17))
                ..status = ReportStepStatus.passed
                ..duration = const Duration(milliseconds: 100),
            ],
          ),
        ]),
        reportPath: '/project/report.html',
      );

      expect(
        html.indexOf('class="exception"'),
        lessThan(html.indexOf('<ol class="steps">')),
      );
    });

    test('joins run-level error lines into one block', () {
      final html = renderer.render(
        ReportRun(
          tests: const [],
          platform: 'Android',
          deviceName: 'Pixel 9',
          deviceId: 'emulator-5554',
          buildMode: 'debug',
          startedAt: DateTime(2026, 8, 17),
          duration: Duration.zero,
          cliVersion: '4.7.0',
          errors: const ['first line', 'second line'],
        ),
        reportPath: '/project/report.html',
      );

      expect('class="notice notice-error"'.allMatches(html), hasLength(1));
      expect(html, contains('first line\nsecond line'));
    });

    test('escapes HTML and strips terminal colors from exceptions', () {
      final html = renderer.render(
        run([
          testCase(
            name: '<script>alert(1)</script>',
            status: ReportTestStatus.failed,
            error: '\x1B[31mExpected: <Widget>\x1B[0m',
          ),
        ]),
        reportPath: '/project/report.html',
      );

      expect(html, isNot(contains('<script>alert(1)</script>')));
      expect(html, contains('&lt;script&gt;alert(1)&lt;/script&gt;'));
      expect(html, contains('Expected: &lt;Widget&gt;'));
      expect(html, isNot(contains('\x1B[31m')));
    });

    test('links a video relative to the report file', () {
      final html = renderer.render(
        run([
          testCase(videoPath: '/project/integration_test/videos/signs in.mp4'),
        ]),
        reportPath: '/project/integration_test/reports/patrol_report.html',
      );

      expect(html, contains('<video controls'));
      expect(html, contains('src="../videos/signs%20in.mp4"'));
    });

    test('links a video on another drive by its full path', () {
      final html = const HtmlReportRenderer().render(
        run([testCase(videoPath: r'C:\videos\signs in.mp4')]),
        reportPath: r'D:\reports\report.html',
      );

      expect(html, contains('src="file:///C:/videos/signs%20in.mp4"'));
    }, testOn: 'windows');

    test('links a video kept outside the report tree relatively too', () {
      final html = renderer.render(
        run([testCase(videoPath: '/elsewhere/videos/signs_in.mp4')]),
        reportPath: '/project/reports/patrol_report.html',
      );

      expect(html, contains('src="../../elsewhere/videos/signs_in.mp4"'));
    });

    test('renders a message when the run reported no tests', () {
      final html = renderer.render(run([]), reportPath: '/project/report.html');

      expect(html, contains('No tests ran'));
      expect(html, contains('This run reported no tests'));
      expect(html, isNot(contains('All tests passed')));
      // The empty filter result would be a second message about the same thing.
      expect(html, isNot(contains('No test matches')));
    });

    test('does not call a run passed when the test process failed', () {
      final html = renderer.render(
        run([testCase()], failure: 'Gradle test execution failed with code 1'),
        reportPath: '/project/report.html',
      );

      expect(html, contains('Run failed'));
      expect(html, contains('Gradle test execution failed with code 1'));
      expect(html, isNot(contains('All tests passed')));
    });

    test('filters an incomplete test under the failed chip', () {
      final html = renderer.render(
        run([testCase(status: ReportTestStatus.incomplete)]),
        reportPath: '/project/report.html',
      );

      expect(html, contains('data-status="incomplete" data-bucket="failed"'));
    });
  });

  group('HtmlReportRenderer.formatDuration()', () {
    test('formats sub-second, second and minute durations', () {
      expect(
        HtmlReportRenderer.formatDuration(const Duration(milliseconds: 640)),
        '640ms',
      );
      expect(
        HtmlReportRenderer.formatDuration(const Duration(milliseconds: 4200)),
        '4.20s',
      );
      expect(
        HtmlReportRenderer.formatDuration(
          const Duration(seconds: 12, milliseconds: 340),
        ),
        '12.3s',
      );
      expect(
        HtmlReportRenderer.formatDuration(
          const Duration(minutes: 2, seconds: 7),
        ),
        '2m 07s',
      );
    });
  });
}
