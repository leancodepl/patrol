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

  String render(ReportRun run) =>
      renderer.render(run, reportPath: '/project/report.html');

  ReportStep step(String action, ReportStepStatus status) =>
      ReportStep(action: action, startedAt: DateTime(2026, 8, 17))
        ..status = status
        ..duration = status == ReportStepStatus.running
            ? null
            : const Duration(milliseconds: 400);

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
      expect(html, contains('>All 3</button>'));
      expect(html, contains('>Failed 1</button>'));
      expect(html, contains('>Passed 1</button>'));
      expect(html, contains('>Skipped 1</button>'));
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

      expect(
        html,
        contains('class="test is-open" id="test-0" data-status="failed"'),
      );
      expect(html, contains('class="test" id="test-1" data-status="passed"'));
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
      expect(html, contains('Stack trace, 2 frames'));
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
      expect(html, isNot(contains('passed</h1>')));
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
      expect(html, isNot(contains('passed</h1>')));
    });

    test('filters an incomplete test under the failed chip', () {
      final html = renderer.render(
        run([testCase(status: ReportTestStatus.incomplete)]),
        reportPath: '/project/report.html',
      );

      expect(html, contains('data-status="incomplete" data-bucket="failed"'));
    });

    test('words the verdict of a green run by what ran', () {
      expect(
        render(run([testCase(), testCase()])),
        contains('All 2 tests passed'),
      );
      expect(render(run([testCase()])), contains('1 test passed'));
      expect(
        render(run([testCase(), testCase(status: ReportTestStatus.skipped)])),
        contains('1 of 2 tests passed, 1 skipped'),
      );
      final skipped = render(run([testCase(status: ReportTestStatus.skipped)]));
      expect(skipped, contains('Every test was skipped'));
      expect(skipped, contains('<h1><span class="s-skipped">'));
      expect(skipped, isNot(contains('passed</h1>')));
    });

    test('lists failing tests first and names each file once', () {
      final html = render(
        run([
          testCase(name: 'first'),
          testCase(name: 'second'),
          testCase(name: 'breaks', status: ReportTestStatus.failed),
          testCase(name: 'elsewhere', filePath: 'integration_test/b_test.dart'),
        ]),
      );
      expect(html.indexOf('>breaks<'), lessThan(html.indexOf('>first<')));
      // The failing row carries its own file; the others share a heading.
      expect('integration_test/app_test.dart'.allMatches(html), hasLength(2));
      expect('<h2 class="group">'.allMatches(html), hasLength(2));
      expect('<h2 class="sr">Failed tests</h2>'.allMatches(html), hasLength(1));
      // Ids follow the run order, which the strip relies on.
      expect(html, contains('id="test-2" data-status="failed"'));
    });

    test('draws one strip segment per test, as wide as it took', () {
      final html = render(
        run([
          testCase(),
          testCase(
            status: ReportTestStatus.failed,
            duration: const Duration(seconds: 9),
          ),
          testCase(status: ReportTestStatus.skipped, duration: null),
        ]),
      );
      expect(
        html,
        contains(
          '<i class="s-passed" style="flex-grow:3000"></i>'
          '<i class="s-failed" style="flex-grow:9000"></i>'
          '<i class="s-skipped"></i>',
        ),
      );
    });

    test('offers no filter that matches nothing or everything', () {
      final green = render(run([testCase(), testCase()]));
      expect(green, isNot(contains('data-filter=')));
      expect(green, contains('id="search"'));

      final red = render(
        run([testCase(), testCase(status: ReportTestStatus.failed)]),
      );
      expect(red, contains('data-filter="failed"'));
      expect(red, isNot(contains('data-filter="skipped"')));
    });

    test('says each status in words, once', () {
      final html = render(
        run([
          testCase(status: ReportTestStatus.failed),
          testCase(status: ReportTestStatus.skipped, duration: null),
          testCase(status: ReportTestStatus.incomplete, duration: null),
        ]),
      );
      expect(html, contains('<span class="sr">Failed</span>'));
      expect(html, contains('<span class="duration">Skipped</span>'));
      expect(html, contains('<span class="duration">Incomplete</span>'));
      expect(html, isNot(contains('<span class="sr">Skipped</span>')));
    });

    test('marks only the steps that did not pass', () {
      final html = render(
        run([
          testCase(
            status: ReportTestStatus.incomplete,
            steps: [
              step('Tap', ReportStepStatus.passed),
              step('Wait', ReportStepStatus.failed),
              step('Pick', ReportStepStatus.running),
            ],
          ),
        ]),
      );
      expect('<span class="step-icon"></span>'.allMatches(html), hasLength(1));
      expect(html, contains('<span class="step-icon s-failed">'));
      expect(html, contains('<span class="sr">Did not finish</span>'));
    });

    test("drops Flutter's hit-testable note from step names", () {
      final html = render(
        run([
          testCase(
            steps: [
              step(
                'tap widgets with text "Sign in" (considering only '
                'hit-testable widgets with a RenderBox).',
                ReportStepStatus.passed,
              ),
            ],
          ),
        ]),
      );
      expect(
        html,
        contains('tap widgets with text &quot;Sign in&quot;.</span>'),
      );
      expect(html, isNot(contains('hit-testable')));
    });

    test('renders a test with nothing to expand as a plain row', () {
      final html = render(
        run([testCase(status: ReportTestStatus.skipped, duration: null)]),
      );
      expect(html, contains('<div class="test-head">'));
      expect(html, isNot(contains('<button class="test-head"')));
      expect(html, isNot(contains('id="toggle-all"')));
    });

    test('names the tests without a file only next to other groups', () {
      expect(render(run([testCase(filePath: null)])), isNot(contains('<h2')));
      expect(
        render(run([testCase(), testCase(filePath: null)])),
        contains('<h2 class="group">Other tests</h2>'),
      );
    });

    test('tells the strip how many segments share it', () {
      final html = render(
        run([testCase(), testCase(status: ReportTestStatus.failed)]),
      );
      expect(html, contains('style="--tests:2;--failures:1"'));
      // The division by the number of failures must not be by zero.
      expect(render(run([testCase()])), contains('--failures:1"'));
    });

    test('escapes the file path, the video label and the warnings', () {
      final test = testCase(
        name: 'a "b"',
        filePath: '<i>x</i>.dart',
        videoPath: '/project/v.mp4',
      );
      final html = render(
        ReportRun(
          tests: [
            test,
            testCase(
              filePath: '<i>y</i>.dart',
              status: ReportTestStatus.failed,
            ),
          ],
          platform: 'Android',
          deviceName: 'Pixel 9',
          deviceId: 'emulator-5554',
          buildMode: 'debug',
          startedAt: DateTime(2026, 8, 17),
          duration: Duration.zero,
          cliVersion: '4.7.0',
          warnings: const ['<i>z</i>'],
        ),
      );
      for (final name in ['x', 'y', 'z']) {
        expect(html, isNot(contains('<i>$name</i>')));
        expect(html, contains('&lt;i&gt;$name&lt;/i&gt;'));
      }
      expect(html, contains('aria-label="Recording of a &quot;b&quot;"'));
    });

    test('leaves the toolbar and the strip out when no tests ran', () {
      final html = render(run([], failure: 'Gradle failed'));
      expect(html, isNot(contains('id="search"')));
      expect(html, isNot(contains('id="strip"')));
      expect(html, isNot(contains('Pass rate')));
    });

    test("shows Flutter's banner when the message has nothing else", () {
      final html = render(
        run([testCase(status: ReportTestStatus.failed, error: '══╡ BOOM ╞══')]),
      );
      expect(
        html,
        contains('<span class="exception-summary">══╡ BOOM ╞══</span>'),
      );
    });

    test("drops Flutter's banner from the unfolded message", () {
      final html = render(
        run([
          testCase(
            status: ReportTestStatus.failed,
            error:
                '══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞═══\n'
                'The following TestFailure was thrown running a test:\n'
                'Expected: true\n'
                '\n'
                '#0      fail (expect.dart:149:31)',
          ),
        ]),
      );
      expect(html, isNot(contains('EXCEPTION CAUGHT')));
      expect(html, contains('<pre class="exception-message">The following'));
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
