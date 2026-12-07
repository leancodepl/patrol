import 'dart:io' as io;

import 'package:mason_logger/mason_logger.dart' as mason_logger;
import 'package:mason_logger/mason_logger.dart' show darkGray, lightGreen, red;

export 'package:mason_logger/mason_logger.dart';

/// Like [mason_logger.Progress], but not animated.
class ProgressTask implements mason_logger.Progress {
  ProgressTask(this._message, this._stdout) : _stopwatch = Stopwatch() {
    _stopwatch.start();
    _stdout.write('$_dot $_message...\n');
  }

  final Stopwatch _stopwatch;

  final String _message;
  final io.Stdout _stdout;

  @override
  void complete([String? message]) {
    _stopwatch.stop();
    _stdout.write('${lightGreen.wrap('✓')} ${message ?? _message} $_time\n');
  }

  @override
  void fail([String? message]) {
    _stdout.write('${red.wrap('✗')} ${message ?? _message} $_time\n');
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

  List<void Function()>? _held;

  /// Queues this logger's output until [release]. A view that redraws itself
  /// in place holds it: lines printed below the view scroll it out of the
  /// cursor's reach.
  void hold() => _held ??= [];

  /// Prints the output queued since [hold], in order.
  void release() {
    final held = _held;
    _held = null;
    held?.forEach((print) => print());
  }

  /// Writes [message] at once, also while the output is held.
  void writeThrough(String message) => super.write(message);

  void _print(void Function() print) {
    if (_held case final held?) {
      held.add(print);
    } else {
      print();
    }
  }

  mason_logger.Progress task(String message) {
    return ProgressTask(message, io.stdout);
  }

  @override
  void write(String? message) => _print(() => super.write(message));

  @override
  void info(String? message, {mason_logger.LogStyle? style}) =>
      _print(() => super.info(message, style: style));

  @override
  void detail(String? message, {mason_logger.LogStyle? style}) =>
      _print(() => super.detail(message, style: style));

  @override
  void success(String? message, {mason_logger.LogStyle? style}) =>
      _print(() => super.success(message, style: style));

  @override
  void err(String? message, {mason_logger.LogStyle? style}) =>
      _print(() => super.err(message, style: style));

  @override
  void alert(String? message, {mason_logger.LogStyle? style}) =>
      _print(() => super.alert(message, style: style));

  @override
  void warn(
    String? message, {
    String tag = 'WARN',
    mason_logger.LogStyle? style,
  }) => _print(() => super.warn(message, tag: tag));
}
