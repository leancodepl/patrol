import 'dart:io' as io;

import 'package:file/file.dart';
import 'package:mason_logger/mason_logger.dart' as mason_logger;
import 'package:mason_logger/mason_logger.dart' show darkGray, lightGreen, red;

export 'package:mason_logger/mason_logger.dart';

/// Like [mason_logger.Progress], but not animated.
class ProgressTask implements mason_logger.Progress {
  ProgressTask(this._message, this._stdout, {void Function(String)? onWrite})
    : _stopwatch = Stopwatch(),
      _onWrite = onWrite {
    _stopwatch.start();
    _write('$_dot $_message...\n');
  }

  final Stopwatch _stopwatch;

  final String _message;
  final io.Stdout _stdout;
  final void Function(String)? _onWrite;

  void _write(String text) {
    _stdout.write(text);
    _onWrite?.call(text);
  }

  @override
  void complete([String? message]) {
    _stopwatch.stop();
    _write('${lightGreen.wrap('✓')} ${message ?? _message} $_time\n');
  }

  @override
  void fail([String? message]) {
    _write('${red.wrap('✗')} ${message ?? _message} $_time\n');
    _stopwatch.stop();
  }

  final _dot = '${lightGreen.wrap("•")}';

  String get _time {
    final elapsedTime = _stopwatch.elapsed.inMilliseconds;
    final displayInMilliseconds = elapsedTime < 100;
    final time = displayInMilliseconds ? elapsedTime : elapsedTime / 1000;
    final formattedTime = displayInMilliseconds
        ? '${time}ms'
        : '${time.toStringAsFixed(1)}s';
    return '${darkGray.wrap('($formattedTime)')}';
  }

  @override
  void cancel() => throw UnsupportedError('cancel() is not supported');

  @override
  void update(String update) {
    throw UnsupportedError('update() is not supported');
  }
}

class Logger extends mason_logger.Logger {
  Logger({super.level = mason_logger.Level.info});

  io.RandomAccessFile? _logFileHandle;

  /// The file that [startLogFile] mirrors messages to, if any.
  File? get logFile => _logFile;
  File? _logFile;

  /// Starts writing every message to [file], after a file-only [header].
  /// Ignores [level], so the file has the details that the console shows only
  /// with `--verbose`.
  void startLogFile(File file, {String? header}) {
    stopLogFile();
    try {
      file.parent.createSync(recursive: true);
      _logFileHandle = file.openSync(mode: io.FileMode.write);
      _logFile = file;
    } on FileSystemException catch (err) {
      detail('Could not write logs to ${file.path}: ${err.message}');
      return;
    }

    if (header != null) {
      _writeLineToLogFile(header);
    }
  }

  /// Stops writing messages to the file passed to [startLogFile].
  void stopLogFile() {
    final handle = _logFileHandle;
    _logFileHandle = null;
    _logFile = null;
    try {
      handle?.closeSync();
    } on FileSystemException {
      // The run must not fail because its log file could not be closed.
    }
  }

  void _writeToLogFile(String? text) {
    final handle = _logFileHandle;
    if (handle == null || text == null) {
      return;
    }

    try {
      // Synchronous, so the file is complete even if the process is killed.
      handle.writeStringSync(_stripAnsi(text));
    } on FileSystemException {
      stopLogFile();
    }
  }

  void _writeLineToLogFile(String? message) {
    _writeToLogFile('${message ?? ''}\n');
  }

  mason_logger.Progress task(String message) {
    return ProgressTask(message, io.stdout, onWrite: _writeToLogFile);
  }

  @override
  void write(String? message) {
    super.write(message);
    _writeToLogFile(message);
  }

  @override
  void info(String? message, {mason_logger.LogStyle? style}) {
    super.info(message, style: style);
    _writeLineToLogFile(message);
  }

  @override
  void detail(String? message, {mason_logger.LogStyle? style}) {
    super.detail(message, style: style);
    _writeLineToLogFile(message);
  }

  @override
  void success(String? message, {mason_logger.LogStyle? style}) {
    super.success(message, style: style);
    _writeLineToLogFile(message);
  }

  @override
  void err(String? message, {mason_logger.LogStyle? style}) {
    super.err(message, style: style);
    _writeLineToLogFile(message);
  }

  @override
  void alert(String? message, {mason_logger.LogStyle? style}) {
    super.alert(message, style: style);
    _writeLineToLogFile(message);
  }

  @override
  void warn(
    String? message, {
    String tag = 'WARN',
    mason_logger.LogStyle? style,
  }) {
    super.warn(message, tag: tag);
    _writeLineToLogFile(tag.isEmpty ? message : '[$tag] $message');
  }
}

final _ansiEscape = RegExp(r'\x1B\[[0-9;]*[a-zA-Z]');

String _stripAnsi(String text) => text.replaceAll(_ansiEscape, '');
