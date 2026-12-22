import 'dart:convert' show Encoding;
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

  /// The `stdout` this logger was created with.
  final io.Stdout _out = io.stdout;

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

  /// Runs [body] with `stdout` writing through this logger, so that output
  /// waits while the logger holds it. Stream listeners and timers that [body]
  /// registers keep writing through it.
  R routeStdout<R>(R Function() body) {
    final routed = _RoutedStdout(_out, _print);
    return io.IOOverrides.runZoned(body, stdout: () => routed);
  }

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

/// A `stdout` whose writes go through [_print]. A write inside the zone that
/// installs it must not read `stdout` again, so it writes to [_out].
class _RoutedStdout implements io.Stdout {
  _RoutedStdout(this._out, this._print);

  final io.Stdout _out;
  final void Function(void Function() print) _print;

  @override
  void write(Object? object) => _print(() => _out.write(object));

  @override
  void writeln([Object? object = '']) => _print(() => _out.writeln(object));

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _print(() => _out.writeAll(objects, separator));

  @override
  void writeCharCode(int charCode) =>
      _print(() => _out.writeCharCode(charCode));

  @override
  void add(List<int> data) => _print(() => _out.add(data));

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _out.addError(error, stackTrace);

  @override
  Future<void> addStream(Stream<List<int>> stream) => _out.addStream(stream);

  @override
  Future<void> flush() => _out.flush();

  @override
  Future<void> close() => _out.close();

  @override
  Future<void> get done => _out.done;

  @override
  Encoding get encoding => _out.encoding;

  @override
  set encoding(Encoding encoding) => _out.encoding = encoding;

  @override
  String get lineTerminator => _out.lineTerminator;

  @override
  set lineTerminator(String lineTerminator) =>
      _out.lineTerminator = lineTerminator;

  @override
  bool get hasTerminal => _out.hasTerminal;

  @override
  int get terminalColumns => _out.terminalColumns;

  @override
  int get terminalLines => _out.terminalLines;

  @override
  bool get supportsAnsiEscapes => _out.supportsAnsiEscapes;

  @override
  io.IOSink get nonBlocking => _out.nonBlocking;
}
