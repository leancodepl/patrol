import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dispose_scope/dispose_scope.dart';
import 'package:patrol_log/patrol_log.dart';
import 'package:patrol_log/src/duration_extension.dart';
import 'package:patrol_log/src/emojis.dart';

class PatrolLogReader {
  PatrolLogReader({
    required DisposeScope scope,
    required this.listenStdOut,
    required this.log,
    required this.reportPath,
    required this.showFlutterLogs,
    required this.hideTestSteps,
    required this.clearTestSteps,
    this.hideTestLifecycle = false,
    this.testFileSuffix = TestEntry.defaultTestFileSuffix,
    this.onLogEntry,
  }) : _scope = scope;

  final void Function(String) log;
  final String reportPath;
  final bool showFlutterLogs;
  final bool hideTestSteps;
  final bool clearTestSteps;
  final bool hideTestLifecycle;

  /// The project's `patrol.test_file_suffix`, used to recognize the test file
  /// prefix in test names.
  final String testFileSuffix;
  final void Function(Entry entry)? onLogEntry;
  final StreamSubscription<void> Function(
    void Function(String) onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  })
  listenStdOut;
  final DisposeScope _scope;

  /// Stopwatch measuring the whole tests duration.
  final _stopwatch = Stopwatch();

  /// List of tests entries.
  final List<PatrolSingleTestEntry> _singleEntries = [];
  final List<PatrolSingleTestEntry> _openEntries = [];

  /// List of tests names that were skipped.
  final List<String> _skippedTests = [];

  final _controller = StreamController<Entry>.broadcast();
  late final StreamSubscription<Entry> _streamSubscription;

  final Map<String, dynamic> _config = {};

  void listen() {
    // Listen to the entry stream and pretty print the patrol logs.
    readEntries();

    // Parse the output from the process.
    listenStdOut(parse).disposedBy(_scope);
  }

  /// Starts the timer measuring whole tests duration.
  void startTimer() => _stopwatch.start();

  /// Stops the timer measuring whole tests duration.
  void stopTimer() => _stopwatch.stop();

  /// Returns the total number of tests.
  int get totalTests => _singleEntries.length;

  /// Returns the number of tests that passed.
  int get successfulTests =>
      _singleEntries.where((e) => e.status == TestEntryStatus.success).length;

  /// Return list of failed tests.
  List<PatrolSingleTestEntry> get failedTests =>
      _singleEntries.where((e) => e.status == TestEntryStatus.failure).toList();

  /// Returns the number of failed tests.
  int get failedTestsCount => failedTests.length;

  /// Returns the number of skipped tests.
  int get skippedTests =>
      _singleEntries.where((e) => e.status == TestEntryStatus.skip).length;

  /// Returns `String` that have printed in bullet points name of failed tests
  /// with relative path to file that contains the test.
  String get failedTestsList => failedTests
      .map((e) => '  - ${e.nameWithPathFor(testFileSuffix: testFileSuffix)}')
      .join('\n');

  /// Parse the line from the process output.
  void parse(String line) {
    try {
      if (line.contains('PATROL_LOG')) {
        _parsePatrolLog(line);
      } else if (showFlutterLogs) {
        return switch (line) {
          _ when line.contains('(Flutter) flutter:') => _parseFlutterIOsLog(
            line,
          ),
          _ when line.contains('I flutter :') => _parseFlutterAndroidLog(line),
          _ when line.contains('flutter:') => _parseFlutterIOsReleaseLog(line),
          _ when line.contains('Playwright:') => _parsePlaywrightLog(line),
          _ => null,
        };
      }
    } catch (err) {
      log('Error parsing line: $line');
    }
  }

  /// Take line containing PATROL_LOG tag, parse it to [Entry] and add to stream.
  void _parsePatrolLog(String line) {
    final regExp = RegExp('PATROL_LOG (.*)');
    final match = regExp.firstMatch(line);
    try {
      if (match?.group(1) case final firstMatch?) {
        // \134 is the octal representation of backslash
        const octalBackslash = r'\134';
        final json = firstMatch.replaceAll(octalBackslash, r'\');
        final entry = parseEntry(json);

        if (entry case TestEntry _) {
          final testEntry = entry;
          // Skip info test is returned multiple times, so we need to filter it
          if (testEntry.status == TestEntryStatus.skip &&
              !_skippedTests.contains(testEntry.name)) {
            _skippedTests.add(testEntry.name);
            _controller.add(entry);
            onLogEntry?.call(entry);
          } else if (testEntry.status != TestEntryStatus.skip) {
            _controller.add(entry);
            onLogEntry?.call(entry);
          }
        } else {
          _controller.add(entry);
          onLogEntry?.call(entry);
        }
      }
    } catch (err) {
      log('Error parsing line: $line');
    }
  }

  /// Parse the line containing Flutter logs on iOS and print them.
  void _parseFlutterIOsLog(String line) {
    final regExp = RegExp(r'\(Flutter\) (.*)');
    final match = regExp.firstMatch(line);
    if (match?.group(1) case final firstMatch?) {
      log(firstMatch);
    }
  }

  /// Parse the line containing Flutter logs on Android and print them.
  void _parseFlutterAndroidLog(String line) {
    final regExp = RegExp('I flutter (.*)');
    final match = regExp.firstMatch(line);
    if (match?.group(1) case final firstMatch?) {
      log(firstMatch);
    }
  }

  /// Parse the line containing Playwright logs and print them.
  void _parsePlaywrightLog(String line) {
    final regExp = RegExp('Playwright: (.*)');
    final match = regExp.firstMatch(line);
    if (match?.group(1) case final firstMatch?) {
      log(firstMatch);
    }
  }

  /// Parse the line containing Flutter logs on iOS in release mode and print them.
  void _parseFlutterIOsReleaseLog(String line) {
    final regExp = RegExp('flutter: (.*)');
    final match = regExp.firstMatch(line);
    if (match?.group(1) case final firstMatch?) {
      log(firstMatch);
    }
  }

  /// Parses patrol log entry from JSON.
  static Entry parseEntry(String entryJson) {
    final json = jsonDecode(entryJson) as Map<String, dynamic>;

    final type = EntryType.byName(json['type'] as String);
    return switch (type) {
      EntryType.step => StepEntry.fromJson(json),
      EntryType.test => TestEntry.fromJson(json),
      EntryType.log => LogEntry.fromJson(json),
      EntryType.error => ErrorEntry.fromJson(json),
      EntryType.warning => WarningEntry.fromJson(json),
      EntryType.config => ConfigEntry.fromJson(json),
    };
  }

  /// Read the entries from the stream and print them to the console.
  Future<void> readEntries() async {
    var stepsCounter = 0;
    var logsCounter = 0;

    _streamSubscription = _controller.stream.listen((entry) {
      switch (entry) {
        case TestEntry()
            when entry.status == TestEntryStatus.skip ||
                entry.status == TestEntryStatus.start:
          // Create a new single test entry for the test that is starting or is skipped.
          final singleEntry = PatrolSingleTestEntry(entry);
          _singleEntries.add(singleEntry);
          if (entry.status == TestEntryStatus.start) {
            _openEntries.add(singleEntry);
          }

          // Print the test entry to the console.
          if (!hideTestLifecycle) {
            log(entry.pretty(testFileSuffix: testFileSuffix));
          }

          // Reset the counters needed for clearing the lines.
          stepsCounter = 0;
          logsCounter = 0;
        case TestEntry():
          // Close the matching test entry by name.
          final singleEntry = _takeOpenSingleEntry(entry.name);
          singleEntry?.closeTest(entry);

          // Optionally clear all printed [StepEntry] and [LogEntry].
          if (!showFlutterLogs &&
              clearTestSteps &&
              entry.status != TestEntryStatus.failure) {
            // +1 for the test-start line, but only if it was actually printed.
            final lifecycleLine = hideTestLifecycle ? 0 : 1;
            _clearLines(stepsCounter + logsCounter + lifecycleLine);
          }

          final executionTime = singleEntry?.executionTime.inSeconds;
          // Print test entry summary to console.
          if (!hideTestLifecycle) {
            log(
              '${entry.pretty(testFileSuffix: testFileSuffix)} '
              '${executionTime != null ? '${AnsiCodes.gray}(${executionTime}s)${AnsiCodes.reset}' : ''}',
            );
          }
        case StepEntry():
          final openEntry = _currentOpenSingleEntry();
          if (openEntry == null) {
            break;
          }
          openEntry.addEntry(entry);
          if (!hideTestSteps) {
            // Clear the previous line it's not the new step, or increment counter
            // for new step
            if (entry.status == StepEntryStatus.start) {
              stepsCounter++;
            } else if (clearTestSteps) {
              _clearPreviousLine();
            }

            // Print the step entry to the console.
            log(entry.pretty(number: stepsCounter));
          }
        case LogEntry():
          final openEntry = _currentOpenSingleEntry();
          if (openEntry == null) {
            break;
          }
          openEntry.addEntry(entry);
          logsCounter++;

          // Print the log entry to the console.
          log(entry.pretty());

        case ErrorEntry():
        case WarningEntry():
          log(entry.pretty());
        case ConfigEntry():
          _readConfig(entry);
      }
    });
  }

  PatrolSingleTestEntry? _currentOpenSingleEntry() {
    for (var i = _singleEntries.length - 1; i >= 0; i--) {
      if (_singleEntries[i].closingTestEntry == null) {
        return _singleEntries[i];
      }
    }
    return null;
  }

  /// Takes the oldest open entry that [testName] of a finish entry belongs to.
  ///
  /// The first word of a description can look like a file prefix, e.g.
  /// `unit_test grants permission`, so names are compared as they are before
  /// comparing them without their prefix.
  PatrolSingleTestEntry? _takeOpenSingleEntry(String testName) {
    final strippedTestName = _stripFilePrefix(testName);
    final matchers = <bool Function(String startName)>[
      (startName) => startName == testName,
      (startName) => startName == strippedTestName,
      (startName) => _stripFilePrefix(startName) == testName,
      (startName) => _stripFilePrefix(startName) == strippedTestName,
    ];

    for (final matches in matchers) {
      final index = _openEntries.indexWhere((entry) => matches(entry.name));
      if (index != -1) {
        return _openEntries.removeAt(index);
      }
    }

    return null;
  }

  /// Finish entries on web/mobile may contain a prefix, e.g. `web.some_test`,
  /// `patrol_test.app_test` or, for a top-level test file, `app_test`. This
  /// returns [testName] without that prefix.
  String _stripFilePrefix(String testName) {
    final firstSpace = testName.indexOf(' ');
    if (firstSpace == -1) {
      return testName;
    }

    final firstToken = testName.substring(0, firstSpace);
    final fileNameSuffix = TestEntry.fileNameSuffix(testFileSuffix);
    final hasFileNameSuffix =
        fileNameSuffix.isNotEmpty && firstToken.endsWith(fileNameSuffix);
    if (!firstToken.contains('.') && !hasFileNameSuffix) {
      return testName;
    }

    return testName.substring(firstSpace + 1);
  }

  /// Read the config passed by [PatrolLogWriter].
  void _readConfig(ConfigEntry entry) {
    if (_config.isNotEmpty) {
      return;
    }

    _config.addAll(entry.config);

    if (_config['printLogs'] == false) {
      final warningEntry = WarningEntry(
        message:
            'Printing flutter steps is disabled in the config. '
            'To enable it, set `PatrolTesterConfig(printLogs: true)`.',
      );

      log(warningEntry.pretty());
    }
  }

  /// Returns a summary of the test results. That contains:
  ///
  /// - Total number of tests
  /// - Number of successful tests
  /// - Number of failed tests
  /// - List of failed tests
  /// - Number of skipped tests
  /// - Path to the report file
  /// - Duration of the tests
  String get summary =>
      '\n${AnsiCodes.bold}Test summary:${AnsiCodes.reset}\n'
      '${Emojis.total} Total: $totalTests\n'
      '${Emojis.success} Successful: $successfulTests\n'
      '${Emojis.failure} Failed: $failedTestsCount\n'
      '${failedTestsCount > 0 ? '$failedTestsList\n' : ''}'
      '${Emojis.skip} Skipped: $skippedTests\n'
      '${Emojis.report} Report: ${reportPath.replaceAll(' ', '%20')}\n'
      '${Emojis.duration} Duration: ${_stopwatch.elapsed.toFormattedString()}\n';

  /// Closes the stream subscription and the stream controller.
  void close() {
    _streamSubscription.cancel();
    _controller.close();
  }

  /// Clears `number` of lines from the console output.
  void _clearLines(int number) {
    for (var i = 0; i < number; i++) {
      _clearPreviousLine();
    }
  }

  /// Clears the previous line from the console output.
  void _clearPreviousLine() {
    // Move the cursor up one line and clear the line
    stdout.write('\x1B[A\x1B[K');
  }
}
