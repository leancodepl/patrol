import 'package:collection/collection.dart';
import 'package:patrol_cli/src/report/report_model.dart';
import 'package:patrol_log/patrol_log.dart';

/// Builds a [ReportRun] out of the `patrol_log` entry stream.
///
/// The entries come from `PatrolLogReader`, which parses the same `PATROL_LOG`
/// lines on every platform (logcat on Android, the syslog stream on iOS,
/// Playwright's output on web), so every platform ends up with the same report.
class ReportCollector {
  /// Creates a collector for tests declared in [testDirectory], in files ending
  /// with [testFileSuffix].
  ///
  /// Pass [interleaved] when several workers write into the same log stream.
  /// Entries don't say which worker they come from, so steps and logs can't be
  /// told apart and are left out.
  ///
  /// Pass [mayRetry] when a failed test can run again under the same name.
  ReportCollector({
    String? testDirectory,
    String testFileSuffix = '_test.dart',
    Map<String, String> testFilePaths = const {},
    bool interleaved = false,
    bool mayRetry = false,
  }) : _testDirectory = testDirectory,
       _testFileSuffix = testFileSuffix,
       _testFilePaths = testFilePaths,
       _interleaved = interleaved,
       _mayRetry = mayRetry {
    if (interleaved) {
      _warnings.add(
        'Tests ran on several workers, so steps and logs are not reported, and '
        'the exceptions of tests failing at the same time can be mixed up.',
      );
    }
  }

  final String? _testDirectory;
  final String _testFileSuffix;
  final Map<String, String> _testFilePaths;
  final bool _interleaved;
  final bool _mayRetry;

  /// What [_testFileSuffix] looks like at the end of a logged file prefix,
  /// where the bundler drops `.dart` and replaces special characters with `_`.
  late final String _prefixMarker = _testFileSuffix
      .replaceFirst(RegExp(r'\.dart$'), '')
      .replaceAll(RegExp('[^a-zA-Z0-9_]'), '_');

  /// Test cases in the order they were started.
  final List<ReportTest> _tests = [];

  /// The test currently running, and its currently running step.
  ///
  /// Steps and logs arrive far more often than tests do, so the entries they
  /// attach to are tracked directly instead of being searched for on each one.
  ReportTest? _openTest;
  ReportStep? _openStep;

  final List<String> _warnings = [];
  final List<String> _errors = [];

  /// Test whose failure details are still arriving.
  ///
  /// `patrol` logs the failure entry without an error and sends the exception
  /// right after it, one [ErrorEntry] per line: Android's logcat cuts a log
  /// line at about 1 KB, and a cut `PATROL_LOG` line loses the whole entry.
  ReportTest? _failureDetailsTarget;

  /// Returns an `onLogEntry` callback that feeds this collector and then
  /// delegates to [next].
  void Function(Entry entry) wrapOnLogEntry(void Function(Entry entry)? next) {
    return (entry) {
      handleEntry(entry);
      next?.call(entry);
    };
  }

  /// Records a single log [entry].
  void handleEntry(Entry entry) {
    switch (entry) {
      case TestEntry():
        _handleTestEntry(entry);
      case StepEntry():
        _handleStepEntry(entry);
      case LogEntry():
        _handleLogEntry(entry);
      case ErrorEntry():
        _appendErrorLine(entry.message);
      case WarningEntry():
        _warnings.add(entry.message);
      case ConfigEntry():
        break;
    }
  }

  /// Attaches the video saved for [testName] to its test case.
  ///
  /// Videos arrive late and in any order, so only the full logged name counts:
  /// a missing video is better than another test's.
  void registerVideo({required String testName, required String videoPath}) {
    _tests
            .firstWhereOrNull(
              (test) => test.logName == testName && test.videoPath == null,
            )
            ?.videoPath =
        videoPath;
  }

  /// Builds the report of the finished run.
  ///
  /// [failure] says why the test process failed, or is `null` when it passed.
  /// It is dropped when a test failed too: that test already explains it.
  ReportRun build({
    required String platform,
    required String deviceName,
    required String deviceId,
    required String buildMode,
    required DateTime startedAt,
    required Duration duration,
    required String cliVersion,
    String? appDescription,
    String? flavor,
    String? nativeReportPath,
    String? failure,
  }) {
    for (final test in _tests) {
      test.error = _trimmedOrNull(test.error);
    }

    final warnings = [..._warnings];
    if (failure == null) {
      // Every test passed, so only the log entry got lost.
      final unreported = _tests
          .where((test) => test.status == ReportTestStatus.incomplete)
          .toList();
      for (final test in unreported) {
        test.status = ReportTestStatus.passed;
        warnings.add(
          'The end of "${test.name}" was not logged. It is shown as passed, '
          'because the run succeeded.',
        );
      }
    }

    return ReportRun(
      tests: List<ReportTest>.unmodifiable(_tests),
      platform: platform,
      deviceName: deviceName,
      deviceId: deviceId,
      buildMode: buildMode,
      startedAt: startedAt,
      duration: duration,
      cliVersion: cliVersion,
      appDescription: appDescription,
      flavor: flavor,
      nativeReportPath: nativeReportPath,
      failure: _tests.any((test) => test.isUnsuccessful) ? null : failure,
      warnings: warnings,
      errors: List<String>.unmodifiable(_errors),
    );
  }

  void _handleTestEntry(TestEntry entry) {
    final parsed = _parseName(entry.name);
    // Any new lifecycle event ends the previous failure's detail lines, unless
    // it comes from another worker.
    if (!_interleaved || entry.status == TestEntryStatus.failure) {
      _failureDetailsTarget = null;
    }

    ReportTest addTest(ReportTestStatus status) {
      final test = ReportTest(
        name: parsed.description,
        logName: entry.name,
        filePath: _filePath(parsed.filePrefix),
        startedAt: entry.timestamp,
        status: status,
      );
      _tests.add(test);
      return test;
    }

    switch (entry.status) {
      case TestEntryStatus.start:
        _dropRetriedAttempt(entry.name);
        _openTest = addTest(ReportTestStatus.incomplete);
        _openStep = null;

      case TestEntryStatus.skip:
        addTest(ReportTestStatus.skipped);

      case TestEntryStatus.success:
      case TestEntryStatus.failure:
        final status = entry.status == TestEntryStatus.success
            ? ReportTestStatus.passed
            : ReportTestStatus.failed;
        final openTest = _takeOpenTest(entry.name, parsed.description);
        if (openTest == null) {
          // A failing `setUp` logs no start entry, also when it is retried.
          _dropRetriedAttempt(entry.name);
        }
        // Without an open test the start entry got lost; the result must not.
        final test = (openTest ?? addTest(status))
          ..status = status
          ..error = _trimmedOrNull(entry.error);
        if (openTest != null) {
          test.duration = entry.timestamp.difference(test.startedAt);
        }
        if (test == _openTest) {
          _openTest = null;
          _openStep = null;
        }

        // Nothing to stitch when the entry already carried the exception.
        if (status == ReportTestStatus.failed && test.error == null) {
          _failureDetailsTarget = test;
        }
    }
  }

  /// Forgets the unsuccessful attempt of a test that runs again, because only
  /// the last attempt counts.
  ///
  /// Without retries, a repeated name means two tests with the same name.
  void _dropRetriedAttempt(String logName) {
    if (!_mayRetry) {
      return;
    }
    final attempt = _tests.firstWhereOrNull(
      (test) => test.logName == logName && test.isUnsuccessful,
    );
    if (attempt == null) {
      return;
    }

    _tests.remove(attempt);
    if (_failureDetailsTarget == attempt) {
      _failureDetailsTarget = null;
    }
    final outcome = attempt.status == ReportTestStatus.failed
        ? 'failed'
        : 'did not finish';
    _warnings.add('"${attempt.name}" $outcome and was retried.');
  }

  /// Appends one line of a failure message, either to the test it belongs to
  /// or, when no test is failing, to the run-level errors.
  void _appendErrorLine(String line) {
    final target = _failureDetailsTarget;
    if (target == null) {
      _errors.add(line);
      return;
    }

    final existing = target.error;
    target.error = existing == null ? line : '$existing\n$line';
  }

  void _handleStepEntry(StepEntry entry) {
    if (_interleaved) {
      return;
    }
    _failureDetailsTarget = null;
    final test = _openTest;
    if (test == null) {
      return;
    }

    switch (entry.status) {
      case StepEntryStatus.start:
        final step = ReportStep(
          action: entry.action,
          startedAt: entry.timestamp,
        );
        test.steps.add(step);
        _openStep = step;
      case StepEntryStatus.success:
      case StepEntryStatus.failure:
        // Steps can overlap, e.g. an un-awaited `acceptNextDialog()`.
        final step = test.steps.lastWhereOrNull(
          (step) =>
              step.status == ReportStepStatus.running &&
              step.action == entry.action,
        );
        if (step == null) {
          return;
        }
        step
          ..status = entry.status == StepEntryStatus.success
              ? ReportStepStatus.passed
              : ReportStepStatus.failed
          ..duration = entry.timestamp.difference(step.startedAt);
        if (step == _openStep) {
          _openStep = null;
        }
    }
  }

  void _handleLogEntry(LogEntry entry) {
    if (_interleaved) {
      return;
    }
    final test = _openTest;
    if (test == null) {
      return;
    }
    // A log printed between two steps goes under the first, to keep the order.
    final step = _openStep ?? test.steps.lastOrNull;
    (step?.logs ?? test.logs).add(entry.message);
  }

  /// The oldest unfinished test a finish entry belongs to.
  ///
  /// The description is the fallback, because a finish entry can carry a longer
  /// file prefix than its start entry.
  ReportTest? _takeOpenTest(String logName, String description) {
    final open = _tests.where(
      (test) => test.status == ReportTestStatus.incomplete,
    );
    return open.firstWhereOrNull((test) => test.logName == logName) ??
        open.firstWhereOrNull((test) => test.name == description);
  }

  String? _filePath(String? filePrefix) {
    if (filePrefix == null) {
      return null;
    }
    if (_testFilePaths[filePrefix] case final path?) {
      return path;
    }
    // A guess: the prefix has `_` in place of e.g. hyphens.
    final base = filePrefix.substring(
      0,
      filePrefix.length - _prefixMarker.length,
    );
    final file = '${base.replaceAll('.', '/')}$_testFileSuffix';
    final directory = _testDirectory;
    return directory == null || directory.isEmpty ? file : '$directory/$file';
  }

  static String? _trimmedOrNull(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  /// Splits a logged test name into its file prefix and description.
  ///
  /// Patrol logs a test as `<file prefix> <description>`, where the prefix is
  /// the test file path with `.` as the separator, e.g.
  /// `permissions.permissions_location_test opens settings`. Names logged
  /// without a prefix are returned as-is, so the description never loses its
  /// first word.
  _TestName _parseName(String name) {
    final firstSpace = name.indexOf(' ');
    if (firstSpace == -1 || _prefixMarker.isEmpty) {
      return _TestName(null, name);
    }

    final firstToken = name.substring(0, firstSpace);
    return firstToken.endsWith(_prefixMarker)
        ? _TestName(firstToken, name.substring(firstSpace + 1))
        : _TestName(null, name);
  }
}

class _TestName {
  _TestName(this.filePrefix, this.description);

  final String? filePrefix;
  final String description;
}
