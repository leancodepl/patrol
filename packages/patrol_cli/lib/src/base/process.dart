import 'dart:async';
import 'dart:convert' show Encoding, LineSplitter, Utf8Decoder;
import 'dart:io' show Process, ProcessResult, ProcessStartMode, systemEncoding;

import 'package:dispose_scope/dispose_scope.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:process/process.dart';

class LoggingLocalProcessManager extends LocalProcessManager {
  const LoggingLocalProcessManager({required Logger logger}) : _logger = logger;

  final Logger _logger;

  @override
  Future<Process> start(
    List<Object> command, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    ProcessStartMode mode = ProcessStartMode.normal,
  }) {
    if (_logger.level == Level.verbose) {
      _logger.detail(cyan.wrap(formatCommandForLog(command)));
    }
    return super.start(
      command,
      workingDirectory: workingDirectory,
      environment: environment,
      includeParentEnvironment: includeParentEnvironment,
      runInShell: runInShell,
      mode: mode,
    );
  }

  @override
  Future<ProcessResult> run(
    List<Object> command, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    Encoding? stdoutEncoding = systemEncoding,
    Encoding? stderrEncoding = systemEncoding,
  }) {
    if (_logger.level == Level.verbose) {
      _logger.detail(cyan.wrap(formatCommandForLog(command)));
    }
    return super.run(
      command,
      workingDirectory: workingDirectory,
      environment: environment,
      includeParentEnvironment: includeParentEnvironment,
      runInShell: runInShell,
      stdoutEncoding: stdoutEncoding,
      stderrEncoding: stderrEncoding,
    );
  }
}

/// Formats [command] as a `$ ...` line for the verbose log, with the value of
/// every dart-define replaced by `***`, so that `.patrol.env` values don't end
/// up in logs. Patrol's own `PATROL_*` defines stay visible.
String formatCommandForLog(List<Object> command) {
  final parts = <String>[];
  var maskNext = false;
  for (final part in command.map((e) => e.toString())) {
    if (maskNext) {
      parts.add(_maskDefineValue(part));
      maskNext = false;
    } else if (part == '--dart-define') {
      parts.add(part);
      maskNext = true;
    } else if (part.startsWith('--dart-define=')) {
      final define = part.substring('--dart-define='.length);
      parts.add('--dart-define=${_maskDefineValue(define)}');
    } else if (part.startsWith('-Pdart-defines=')) {
      parts.add('-Pdart-defines=***');
    } else {
      parts.add(part);
    }
  }
  return '\$ ${parts.join(' ')}';
}

String _maskDefineValue(String define) {
  final separator = define.indexOf('=');
  if (separator == -1) {
    return define;
  }
  final key = define.substring(0, separator);
  if (key.startsWith('PATROL_')) {
    return define;
  }
  return '$key=***';
}

extension ProcessListeners on Process {
  StreamSubscription<void> listenStdOut(
    void Function(String) onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          onData,
          onError: onError,
          onDone: onDone,
          cancelOnError: cancelOnError,
        );
  }

  StreamSubscription<void> listenStdErr(
    void Function(String) onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          onData,
          onError: onError,
          onDone: onDone,
          cancelOnError: cancelOnError,
        );
  }
}

extension ProcessDisposers on Process {
  void disposed(DisposeScope disposeScope) {
    disposeScope.addDispose(kill);
  }
}

extension ProcessResultX on ProcessResult {
  /// A shortcut to avoid typing `as String` every time.
  ///
  /// If [stdout] is not a String, this will crash.
  String get stdOut => stdout as String;

  /// A shortcut to avoid typing `as String` every time.
  ///
  /// If [stderr] is not a String, this will crash.
  String get stdErr => stderr as String;
}
