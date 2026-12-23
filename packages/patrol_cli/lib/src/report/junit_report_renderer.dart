import 'dart:convert';

import 'package:path/path.dart' as path;
import 'package:patrol_cli/src/report/report_model.dart';
import 'package:patrol_cli/src/report/report_text.dart';

/// Renders a [ReportRun] as JUnit XML, the format CI systems read test results
/// from.
///
/// There is no official schema. The output sticks to what Jenkins, GitLab and
/// the common GitHub Actions reporters understand: a suite per test file, with
/// steps and logs in `<system-out>`.
class JUnitReportRenderer {
  /// Creates a renderer.
  const JUnitReportRenderer();

  static const _maxMessageLength = 200;
  static const _unfinishedMessage =
      'The test did not finish: the app crashed or the run was interrupted.';

  /// Renders [run] into XML.
  ///
  /// Video paths are made relative to [rootPath], the project root.
  String render(ReportRun run, {required String rootPath}) {
    final suites = <String, List<ReportTest>>{};
    for (final test in run.tests) {
      suites.putIfAbsent(_className(test), () => []).add(test);
    }

    final runFailed = run.failure != null;
    final buffer = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln(
        _tag('testsuites', {
          'name': 'patrol',
          'tests': '${run.totalCount + (runFailed ? 1 : 0)}',
          'failures': '${run.failedCount}',
          'errors': '${run.incompleteCount + (runFailed ? 1 : 0)}',
          'skipped': '${run.skippedCount}',
          'time': _seconds(run.duration),
        }),
      );
    suites.forEach(
      (name, tests) => _writeSuite(buffer, run, name, tests, rootPath),
    );
    if (runFailed) {
      _writeRunFailure(buffer, run);
    }
    buffer.writeln('</testsuites>');
    return buffer.toString();
  }

  void _writeSuite(
    StringBuffer buffer,
    ReportRun run,
    String name,
    List<ReportTest> tests,
    String rootPath,
  ) {
    int count(ReportTestStatus status) =>
        tests.where((test) => test.status == status).length;

    _openSuite(
      buffer,
      run,
      name: name,
      tests: tests.length,
      failures: count(ReportTestStatus.failed),
      errors: count(ReportTestStatus.incomplete),
      skipped: count(ReportTestStatus.skipped),
      duration: tests.fold<Duration>(
        Duration.zero,
        (sum, test) => sum + (test.duration ?? Duration.zero),
      ),
    );
    for (final test in tests) {
      _writeTest(buffer, test, name, rootPath);
    }
    buffer.writeln('  </testsuite>');
  }

  /// CI only looks at test cases, so a run that failed without a failing test
  /// needs one of its own to show up as red.
  void _writeRunFailure(StringBuffer buffer, ReportRun run) {
    const name = 'patrol.run';
    final body = [run.failure!, ...run.errors].join('\n');

    _openSuite(buffer, run, name: name, tests: 1, errors: 1);
    buffer
      ..writeln(
        '    ${_tag('testcase', {'classname': name, 'name': 'Test run', 'time': _seconds(null)})}',
      )
      ..writeln(
        '      ${_tag('error', {'message': _message(run.failure!)})}'
        '${_text(body)}</error>',
      )
      ..writeln('    </testcase>')
      ..writeln('  </testsuite>');
  }

  void _openSuite(
    StringBuffer buffer,
    ReportRun run, {
    required String name,
    required int tests,
    int failures = 0,
    int errors = 0,
    int skipped = 0,
    Duration? duration,
  }) {
    final properties = {
      'platform': run.platform,
      'device': run.deviceName,
      'deviceId': run.deviceId,
      'buildMode': run.buildMode,
      'flavor': ?run.flavor,
      'patrolCli': run.cliVersion,
    };

    buffer
      ..writeln(
        '  ${_tag('testsuite', {'name': name, 'tests': '$tests', 'failures': '$failures', 'errors': '$errors', 'skipped': '$skipped', 'time': _seconds(duration), 'timestamp': _timestamp(run.startedAt), 'hostname': run.deviceName})}',
      )
      ..writeln('    <properties>');
    properties.forEach(
      (name, value) => buffer.writeln(
        '      ${_tag('property', {'name': name, 'value': value}, close: true)}',
      ),
    );
    buffer.writeln('    </properties>');
  }

  void _writeTest(
    StringBuffer buffer,
    ReportTest test,
    String className,
    String rootPath,
  ) {
    buffer.writeln(
      '    ${_tag('testcase', {'classname': className, 'name': test.name, 'file': ?test.filePath, 'time': _seconds(test.duration)})}',
    );

    if (test.videoPath case final videoPath?) {
      final video = _tag('property', {
        'name': 'video',
        'value': _relativeTo(rootPath, videoPath),
      }, close: true);
      buffer.writeln('      <properties>$video</properties>');
    }

    final error = test.error == null ? null : stripAnsi(test.error!);
    switch (test.status) {
      case ReportTestStatus.passed:
        break;
      case ReportTestStatus.skipped:
        buffer.writeln('      <skipped/>');
      case ReportTestStatus.failed:
        final message = error == null
            ? 'Test failed'
            : exceptionSummary(splitException(error).$1);
        buffer.writeln(
          '      ${_tag('failure', {'message': _message(message)})}'
          '${_text(error ?? message)}</failure>',
        );
      case ReportTestStatus.incomplete:
        buffer.writeln(
          '      ${_tag('error', {'message': _unfinishedMessage})}'
          '$_unfinishedMessage</error>',
        );
    }

    final output = _output(test);
    if (output.isNotEmpty) {
      buffer.writeln(
        '      <system-out>${_text(output.join('\n'))}</system-out>',
      );
    }
    buffer.writeln('    </testcase>');
  }

  /// The test's logs and steps, a line each, with a step's logs indented.
  List<String> _output(ReportTest test) => [
    ...test.logs,
    for (final (index, step) in test.steps.indexed) ...[
      _stepLine(index + 1, step),
      for (final log in step.logs) '   $log',
    ],
  ];

  String _stepLine(int number, ReportStep step) {
    final duration = step.duration;
    final suffix = duration == null ? '' : ' (${_seconds(duration)}s)';
    return '$number. [${step.status.name}] ${step.action}$suffix';
  }

  /// The file path as a dotted name, e.g. `patrol_test.auth.login_test`, which
  /// Jenkins splits into a package and a class.
  String _className(ReportTest test) {
    final filePath = test.filePath;
    if (filePath == null) {
      return 'patrol.unknown_file';
    }
    return path.posix
        .split(path.posix.normalize(path.posix.withoutExtension(filePath)))
        .where((segment) => segment != '/')
        .join('.');
  }

  /// [filePath] relative to [rootPath] with forward slashes, or absolute when
  /// it is somewhere else.
  String _relativeTo(String rootPath, String filePath) =>
      path.isWithin(rootPath, filePath)
      ? path.split(path.relative(filePath, from: rootPath)).join('/')
      : filePath;

  static String _message(String value) {
    final line = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    return line.length <= _maxMessageLength
        ? line
        : '${line.substring(0, _maxMessageLength - 1)}…';
  }

  static String _seconds(Duration? duration) =>
      ((duration ?? Duration.zero).inMicroseconds /
              Duration.microsecondsPerSecond)
          .toStringAsFixed(3);

  static String _timestamp(DateTime dateTime) =>
      DateTime.fromMillisecondsSinceEpoch(
        dateTime.millisecondsSinceEpoch,
        isUtc: true,
      ).toIso8601String();

  static String _tag(
    String name,
    Map<String, String> attributes, {
    bool close = false,
  }) {
    final buffer = StringBuffer('<$name');
    attributes.forEach(
      (name, value) => buffer.write(' $name="${_attribute(value)}"'),
    );
    return (buffer..write(close ? '/>' : '>')).toString();
  }

  static const _attributeEscape = HtmlEscape(HtmlEscapeMode.attribute);
  static const _textEscape = HtmlEscape(HtmlEscapeMode.element);

  /// Characters XML 1.0 doesn't allow, not even escaped.
  static final _illegalCharacters = RegExp(
    r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]',
  );

  static String _legal(String value) =>
      stripAnsi(value).replaceAll(_illegalCharacters, '\uFFFD');

  static String _text(String value) => _textEscape.convert(_legal(value));

  /// Line breaks and tabs are escaped too, or a parser reads them as spaces.
  static String _attribute(String value) => _attributeEscape
      .convert(_legal(value))
      .replaceAll('\n', '&#10;')
      .replaceAll('\r', '&#13;')
      .replaceAll('\t', '&#9;');
}
