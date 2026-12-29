import 'dart:convert';
import 'dart:math' as math;

import 'package:path/path.dart' as path;

import 'package:patrol_cli/src/report/html_report_assets.dart';
import 'package:patrol_cli/src/report/report_model.dart';
import 'package:patrol_cli/src/report/report_text.dart';

/// Renders a [ReportRun] as a single self-contained HTML page.
///
/// Everything the page needs is inlined, so the file can be opened straight
/// from disk or uploaded as a CI artifact. Videos are the one exception: they
/// are linked relatively, because inlining megabytes of MP4 would make the
/// report unusable.
class HtmlReportRenderer {
  /// Creates a renderer.
  const HtmlReportRenderer();

  /// Renders [run] into HTML.
  ///
  /// [reportPath] is where the file will be written; video links are made
  /// relative to its directory so moving the report together with the video
  /// directory keeps them working.
  String render(ReportRun run, {required String reportPath}) {
    final reportDirectory = path.dirname(path.absolute(reportPath));
    final buffer = StringBuffer();

    final title =
        'Patrol report · ${run.appDescription ?? run.platform} '
        '· ${run.passedCount}/${run.totalCount} passed';

    buffer
      ..writeln('<!DOCTYPE html>')
      ..writeln('<html lang="en" data-theme="dark">')
      ..writeln('<head>')
      ..writeln('<meta charset="utf-8">')
      ..writeln(
        '<meta name="viewport" content="width=device-width, initial-scale=1">',
      )
      ..writeln('<title>${_escape(title)}</title>')
      ..writeln('<link rel="icon" href="$dashboardFavicon">')
      ..writeln('<style>$dashboardCss</style>')
      ..writeln('<script>$dashboardThemeJs</script>')
      ..writeln('</head>')
      ..writeln('<body>')
      ..writeln('<div class="wrap">');

    _writeTopbar(buffer);
    _writeSummary(buffer, run);
    if (run.tests.isNotEmpty) {
      _writeToolbar(buffer, run);
    }
    _writeTests(buffer, run, reportDirectory: reportDirectory);
    _writeFooter(buffer, run);
    buffer
      ..writeln('</div>')
      ..writeln('<script>$dashboardJs</script>')
      ..writeln('</body>')
      ..writeln('</html>');

    return buffer.toString();
  }

  void _writeTopbar(StringBuffer buffer) {
    buffer
      ..writeln('<header class="topbar">')
      ..writeln('<div class="brand">')
      ..writeln(patrolLogoSvg)
      ..writeln('<span class="brand-name">patrol</span>')
      ..writeln('</div>')
      ..writeln('<span class="brand-tag">Test report</span>')
      ..writeln(
        '<button class="btn" id="theme-toggle" type="button">'
        'Switch theme</button>',
      )
      ..writeln('</header>');
  }

  void _writeSummary(StringBuffer buffer, ReportRun run) {
    final total = run.totalCount;
    final tests = total == 1 ? '1 test' : '$total tests';
    final (status, text) = switch (run) {
      _ when run.unsuccessfulCount > 0 => (
        ReportTestStatus.failed,
        '${run.unsuccessfulCount} of $tests failed',
      ),
      _ when run.failure != null => (ReportTestStatus.failed, 'Run failed'),
      _ when total == 0 => (ReportTestStatus.failed, 'No tests ran'),
      _ when run.skippedCount == total => (
        ReportTestStatus.skipped,
        'Every test was skipped',
      ),
      _ when run.skippedCount > 0 => (
        ReportTestStatus.passed,
        '${run.passedCount} of $tests passed, ${run.skippedCount} skipped',
      ),
      _ => (
        ReportTestStatus.passed,
        total == 1 ? '1 test passed' : 'All $total tests passed',
      ),
    };

    // The headline stays in ink; the icon beside it carries the status.
    buffer.writeln(
      '<h1><span class="s-${status.name}">${_statusIcon(status)}</span>'
      '$text</h1>',
    );

    // Patrol logs a multi-line message one entry per line, so the lines are
    // joined back into a single block instead of a tile each.
    final errors = [?run.failure, ...run.errors];
    if (errors.isNotEmpty) {
      buffer.writeln(
        '<div class="notice notice-error"><pre>'
        '${_escape(stripAnsi(errors.join('\n')).trim())}</pre></div>',
      );
    }

    _writeStrip(buffer, run);

    buffer.writeln('<dl class="meta">');
    _writeFact(buffer, run.platform, run.deviceName);
    if (run.appDescription case final app?) {
      _writeFact(buffer, 'App', app);
    }
    _writeFact(buffer, 'Build', run.buildMode);
    if (run.flavor case final flavor?) {
      _writeFact(buffer, 'Flavor', flavor);
    }
    _writeFact(buffer, 'Started', _formatDateTime(run.startedAt));
    _writeFact(buffer, 'Duration', formatDuration(run.duration));
    buffer.writeln('</dl>');

    for (final warning in run.warnings) {
      buffer.writeln(
        '<div class="notice notice-warning">'
        '<span class="s-incomplete">$iconAlert</span>'
        '<span><span class="sr">Warning: </span>'
        '${_escape(stripAnsi(warning))}</span></div>',
      );
    }
  }

  void _writeFact(StringBuffer buffer, String label, String value) {
    buffer.writeln(
      '<div><dt>${_escape(label)}</dt><dd>${_escape(value)}</dd></div>',
    );
  }

  /// One segment per test in run order, the wider the longer the test took.
  void _writeStrip(StringBuffer buffer, ReportRun run) {
    if (run.tests.isEmpty) {
      return;
    }

    buffer.write(
      // Gaps only fit while the segments are few.
      '<div class="strip${run.totalCount <= 60 ? ' sparse' : ''}" id="strip" '
      'style="--tests:${run.totalCount};'
      '--failures:${math.max(1, run.unsuccessfulCount)}" '
      'role="img" aria-label="${run.passedCount} passed, '
      '${run.unsuccessfulCount} failed, ${run.skippedCount} skipped">',
    );
    for (final test in run.tests) {
      final duration = test.duration;
      final width = duration == null
          ? ''
          : ' style="flex-grow:${math.max(1, duration.inMilliseconds)}"';
      buffer.write('<i class="s-${test.status.name}"$width></i>');
    }
    buffer.writeln('</div>');
  }

  void _writeToolbar(StringBuffer buffer, ReportRun run) {
    // A filter that matches nothing, or everything, is not offered.
    final filters = [
      ('failed', 'Failed', run.unsuccessfulCount),
      ('passed', 'Passed', run.passedCount),
      ('skipped', 'Skipped', run.skippedCount),
    ].where((filter) => filter.$3 > 0).toList();

    buffer
      ..writeln('<div class="toolbar">')
      ..writeln(
        '<input class="search" id="search" type="search" '
        'placeholder="Filter tests, files, steps…" '
        'aria-label="Filter tests">',
      );
    if (filters.length > 1) {
      buffer.writeln(
        '<div class="chips" role="group" aria-label="Filter by status">',
      );
      for (final (filter, label, count) in [
        ('all', 'All', run.totalCount),
        ...filters,
      ]) {
        buffer.writeln(
          '<button class="btn chip" type="button" data-filter="$filter" '
          'aria-pressed="${filter == 'all'}">$label $count</button>',
        );
      }
      buffer.writeln('</div>');
    }
    if (run.tests.any((test) => test.hasDetails)) {
      buffer.writeln(
        '<button class="btn" id="toggle-all" type="button">Expand all</button>',
      );
    }
    buffer.writeln('</div>');
  }

  void _writeTests(
    StringBuffer buffer,
    ReportRun run, {
    required String reportDirectory,
  }) {
    if (run.tests.isEmpty) {
      buffer.writeln(
        '<p class="empty">This run reported no tests. Check the console '
        'output for build or device errors.</p>',
      );
      return;
    }

    // Failures are what the report is opened for, so they go first. The rest
    // is grouped by file, which names the file once instead of on every row.
    final failed = <(int, ReportTest)>[];
    final byFile = <String?, List<(int, ReportTest)>>{};
    for (final (index, test) in run.tests.indexed) {
      if (test.isUnsuccessful) {
        failed.add((index, test));
      } else {
        (byFile[test.filePath] ??= []).add((index, test));
      }
    }

    if (failed.isNotEmpty) {
      // Sighted readers get this from the headline and the red rows.
      buffer.writeln('<section><h2 class="sr">Failed tests</h2>');
    }
    for (final (index, test) in failed) {
      buffer.writeln('<div class="panel failed">');
      _writeTest(
        buffer,
        test,
        index: index,
        showFile: true,
        reportDirectory: reportDirectory,
      );
      buffer.writeln('</div>');
    }
    if (failed.isNotEmpty) {
      buffer.writeln('</section>');
    }
    for (final MapEntry(key: file, value: tests) in byFile.entries) {
      buffer.writeln('<section>');
      // A lone group without a file has nothing to name.
      if (file != null || failed.isNotEmpty || byFile.length > 1) {
        buffer.writeln(
          '<h2 class="group">${_escape(file ?? 'Other tests')}</h2>',
        );
      }
      buffer.writeln('<div class="panel">');
      for (final (index, test) in tests) {
        _writeTest(
          buffer,
          test,
          index: index,
          showFile: false,
          reportDirectory: reportDirectory,
        );
      }
      buffer.writeln('</div></section>');
    }
    buffer
      ..writeln(
        '<p class="empty" id="empty" hidden>No test matches the filter.'
        '<button class="btn" id="reset" type="button">Show all tests</button>'
        '</p>',
      )
      ..writeln('<p class="sr" id="live" aria-live="polite"></p>');
  }

  void _writeTest(
    StringBuffer buffer,
    ReportTest test, {
    required int index,
    required bool showFile,
    required String reportDirectory,
  }) {
    // Failed tests are what the report is opened for, so they start expanded.
    final startsOpen = test.hasDetails && test.isUnsuccessful;
    // The filter chip the test is counted under.
    final filter = test.isUnsuccessful ? 'failed' : test.status.name;

    buffer.writeln(
      '<article class="test${startsOpen ? ' is-open' : ''}" id="test-$index" '
      'data-status="${test.status.name}" data-bucket="$filter">',
    );
    _writeTestHead(
      buffer,
      test,
      index: index,
      expanded: startsOpen,
      showFile: showFile,
    );
    if (test.hasDetails) {
      _writeTestBody(
        buffer,
        test,
        index: index,
        reportDirectory: reportDirectory,
      );
    }
    buffer.writeln('</article>');
  }

  void _writeTestHead(
    StringBuffer buffer,
    ReportTest test, {
    required int index,
    required bool expanded,
    required bool showFile,
  }) {
    final duration = test.duration;
    // A row with nothing to expand is not a button.
    final tag = test.hasDetails ? 'button' : 'div';

    buffer
      ..writeln(
        test.hasDetails
            ? '<button class="test-head" type="button" '
                  'aria-expanded="$expanded" aria-controls="test-body-$index">'
            : '<div class="test-head">',
      )
      // The status is said once: by the icon, and in words by the hidden label
      // or, for a test without a duration, in the duration's place.
      ..writeln(
        '<span class="test-status s-${test.status.name}">'
        '${_statusIcon(test.status)}'
        '${duration == null ? '' : '<span class="sr">${test.status.label}</span>'}'
        '</span>',
      )
      ..writeln('<span>')
      ..writeln(
        '<span class="test-name">${_escape(stripAnsi(test.name))}</span>',
      );

    if (test.filePath case final filePath? when showFile) {
      buffer.writeln('<span class="test-file">${_escape(filePath)}</span>');
    }

    buffer
      ..writeln('</span>')
      ..writeln(
        '<span class="duration">'
        '${duration == null ? test.status.label : formatDuration(duration)}'
        '</span>',
      )
      ..writeln(
        '<span class="chevron">${test.hasDetails ? iconChevron : ''}</span>',
      )
      ..writeln('</$tag>');
  }

  void _writeTestBody(
    StringBuffer buffer,
    ReportTest test, {
    required int index,
    required String reportDirectory,
  }) {
    final videoSrc = _videoSrc(test.videoPath, reportDirectory);
    buffer
      ..writeln(
        '<div class="test-body${videoSrc != null ? ' with-video' : ''}" '
        'id="test-body-$index">',
      )
      ..writeln('<div class="test-main">');

    // The exception belongs to the step that broke, so it is folded into that
    // step's row. Without a failing step it goes above the list, still folded.
    final exception = test.error == null
        ? null
        : _exceptionHtml(test.error!, id: 'exception-$index');
    final failingStep = test.steps.lastIndexWhere(
      (step) => step.status == ReportStepStatus.failed,
    );

    if (exception != null && failingStep == -1) {
      buffer.writeln(exception);
    }
    _writeLogs(buffer, test.logs, prelude: true);
    _writeSteps(
      buffer,
      test,
      exception: failingStep == -1 ? null : exception,
      exceptionStepIndex: failingStep,
    );
    buffer.writeln('</div>');

    if (videoSrc != null) {
      _writeVideo(buffer, videoSrc, test);
    }

    buffer.writeln('</div>');
  }

  /// Builds the collapsed exception panel.
  ///
  /// Stack traces run to dozens of lines, so only the reason is shown until the
  /// row is clicked. The message and the stack frames are kept as two blocks
  /// rather than a box per line.
  String _exceptionHtml(String error, {required String id}) {
    final (rawMessage, frames) = splitException(stripAnsi(error));
    // Flutter's banner is a row of box characters that wraps into noise.
    final message = rawMessage
        .split('\n')
        .where((line) => !line.trimLeft().startsWith('══'))
        .join('\n')
        .trim();
    final summary = message.isEmpty ? rawMessage : exceptionSummary(message);

    final buffer = StringBuffer()
      ..write('<div class="exception">')
      ..write(
        '<button class="exception-head" type="button" aria-expanded="false" '
        'aria-controls="$id">'
        '<span class="chevron">$iconChevron</span>'
        '<span class="exception-tag">Exception</span>'
        '<span class="exception-summary">'
        '${_escape(summary)}</span>'
        '</button>',
      )
      ..write('<div class="exception-body" id="$id">');

    if (message.isNotEmpty) {
      buffer.write('<pre class="exception-message">${_escape(message)}</pre>');
    }
    if (frames.isNotEmpty) {
      final count = frames.where(stackFramePattern.hasMatch).length;
      buffer.write(
        '<div class="exception-frames-label">'
        'Stack trace, $count frame${count == 1 ? '' : 's'}</div>'
        // Focusable, so the keyboard can scroll it.
        '<pre class="exception-frames" tabindex="0">'
        '${_escape(frames.join('\n'))}</pre>',
      );
    }

    return (buffer..write('</div></div>')).toString();
  }

  void _writeSteps(
    StringBuffer buffer,
    ReportTest test, {
    String? exception,
    int exceptionStepIndex = -1,
  }) {
    if (test.steps.isEmpty) {
      return;
    }

    final longest = test.longestStepDuration.inMicroseconds;
    buffer.writeln('<ol class="steps">');

    for (var i = 0; i < test.steps.length; i++) {
      final step = test.steps[i];
      final width = longest == 0 || step.duration == null
          ? 0.0
          : step.duration!.inMicroseconds / longest * 100;

      buffer
        ..writeln('<li class="step step-${step.status.name}">')
        ..writeln('<div class="step-row">')
        ..writeln(_stepIcon(step.status))
        ..writeln('<span class="step-index">${i + 1}</span>')
        ..writeln(
          '<span class="step-action">${_escape(stepLabel(step.action))}</span>',
        )
        ..writeln(
          '<span class="step-track" style="--w:${width.toStringAsFixed(1)}%">'
          '</span>',
        )
        ..writeln(
          '<span class="step-duration">'
          '${step.duration == null ? '—' : formatDuration(step.duration!)}'
          '</span>',
        )
        ..writeln('</div>');

      _writeLogs(buffer, step.logs);
      if (exception != null && i == exceptionStepIndex) {
        buffer.writeln(exception);
      }
      buffer.writeln('</li>');
    }

    buffer.writeln('</ol>');
  }

  void _writeLogs(
    StringBuffer buffer,
    List<String> logs, {
    bool prelude = false,
  }) {
    if (logs.isEmpty) {
      return;
    }

    buffer.writeln('<ul class="logs${prelude ? ' prelude' : ''}">');
    for (final log in logs) {
      buffer.writeln('<li class="log">${_escape(stripAnsi(log))}</li>');
    }
    buffer.writeln('</ul>');
  }

  void _writeVideo(StringBuffer buffer, String src, ReportTest test) {
    buffer
      ..writeln('<aside class="video-panel">')
      ..writeln(
        '<video controls preload="metadata" playsinline src="$src" '
        'aria-label="Recording of ${_escape(stripAnsi(test.name))}"></video>',
      )
      ..writeln(
        '<a href="$src" target="_blank" rel="noreferrer">'
        'Open the recording in a new tab</a>',
      )
      ..writeln('</aside>');
  }

  void _writeFooter(StringBuffer buffer, ReportRun run) {
    buffer
      ..writeln('<footer>')
      ..writeln(
        '<span>Generated by patrol_cli ${_escape(run.cliVersion)} on '
        '${_escape(_formatDateTime(DateTime.now()))}</span>',
      )
      ..writeln('<span>Device ${_escape(run.deviceId)}</span>');

    if (run.nativeReportPath case final nativeReport?) {
      buffer.writeln(
        '<span>Platform report: <a href="${_href(nativeReport)}">'
        '${_escape(path.basename(nativeReport))}</a></span>',
      );
    }

    buffer
      ..writeln(
        '<span><a href="https://patrol.leancode.co" target="_blank" '
        'rel="noreferrer">patrol.leancode.co</a></span>',
      )
      ..writeln('</footer>');
  }

  /// Path of the video relative to the report, as a URL.
  String? _videoSrc(String? videoPath, String reportDirectory) {
    if (videoPath == null) {
      return null;
    }

    // A relative link keeps working when the report and the video directory
    // are archived or moved together, e.g. as a CI artifact.
    final relative = path.relative(
      path.absolute(videoPath),
      from: reportDirectory,
    );
    // There is no relative path to another Windows drive.
    return path.isAbsolute(relative)
        ? Uri.file(relative).toString()
        : path.split(relative).map(Uri.encodeComponent).join('/');
  }

  String _href(String filePath) {
    if (filePath.startsWith('file://') ||
        filePath.startsWith('http://') ||
        filePath.startsWith('https://')) {
      return _escape(filePath);
    }
    return _escape(Uri.file(filePath).toString());
  }

  String _statusIcon(ReportTestStatus status) => switch (status) {
    ReportTestStatus.passed => iconCheck,
    ReportTestStatus.failed => iconCross,
    ReportTestStatus.skipped => iconSkip,
    ReportTestStatus.incomplete => iconClock,
  };

  /// A passing step gets no icon: thousands of ticks say nothing, and the one
  /// cross has to stand out.
  String _stepIcon(ReportStepStatus status) => switch (status) {
    ReportStepStatus.passed => '<span class="step-icon"></span>',
    ReportStepStatus.failed =>
      '<span class="step-icon s-failed">$iconCross'
          '<span class="sr">Failed</span></span>',
    ReportStepStatus.running =>
      '<span class="step-icon s-running">$iconClock'
          '<span class="sr">Did not finish</span></span>',
  };

  static String _formatDateTime(DateTime dateTime) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${dateTime.year}-${two(dateTime.month)}-${two(dateTime.day)} '
        '${two(dateTime.hour)}:${two(dateTime.minute)}:${two(dateTime.second)}';
  }

  /// Formats [duration] the way the report shows it: `840ms`, `4.2s`, `2m 07s`.
  static String formatDuration(Duration duration) {
    final microseconds = duration.inMicroseconds;
    if (microseconds < 0) {
      return '0ms';
    }
    if (duration.inMilliseconds < 1000) {
      return '${duration.inMilliseconds}ms';
    }
    if (duration.inSeconds < 60) {
      final seconds = microseconds / Duration.microsecondsPerSecond;
      return '${seconds.toStringAsFixed(seconds < 10 ? 2 : 1)}s';
    }
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds - minutes * 60;
    return '${minutes}m ${seconds.toString().padLeft(2, '0')}s';
  }

  /// Escapes `& < > " '` in a single pass. The values land in attributes as
  /// well as in text, so both quote styles have to go.
  static const _htmlEscape = HtmlEscape(
    HtmlEscapeMode(escapeLtGt: true, escapeQuot: true, escapeApos: true),
  );

  static String _escape(String value) => _htmlEscape.convert(value);
}
