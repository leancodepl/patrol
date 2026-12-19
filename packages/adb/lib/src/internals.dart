import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:adb/src/exceptions.dart';
import 'package:adb/src/extensions.dart';

const _interval = Duration(milliseconds: 100);

/// Calls [isReady], pausing [interval] between calls, until it returns true.
/// Throws [AdbTimeout] naming [what] once [timeout] has passed, including while
/// a call is still pending.
Future<void> waitUntilReady(
  String what,
  Future<bool> Function() isReady, {
  required Duration timeout,
  Duration interval = _interval,
}) async {
  final stopwatch = Stopwatch()..start();
  while (true) {
    final remaining = timeout - stopwatch.elapsed;
    final ready =
        remaining > Duration.zero &&
        await isReady().timeout(remaining, onTimeout: () => false);
    if (ready) {
      return;
    }
    if (stopwatch.elapsed >= timeout) {
      throw AdbTimeout(
        message: '$what was not ready after ${timeout.inSeconds} s',
      );
    }
    await Future<void>.delayed(interval);
  }
}

/// Starts [executable] with [arguments] and waits for it to exit, returning
/// its [io.ProcessResult] with stdout and stderr decoded as UTF-8, like
/// [io.Process.run] does.
///
/// The process is started directly, never through a shell, so the handle
/// refers to the command itself: if [timeout] is given and the process does
/// not exit in time, killing the handle kills the command, not a shell
/// around it that would leave the command running.
///
/// If [timeout] is given and the process does not exit in time, the process
/// is killed and a [TimeoutException] is thrown.
Future<io.ProcessResult> runProcessToCompletion(
  String executable,
  List<String> arguments, {
  Duration? timeout,
}) async {
  final process = await io.Process.start(executable, arguments);

  final stdOut = process.stdout.transform(utf8.decoder).join();
  final stdErr = process.stderr.transform(utf8.decoder).join();

  // Observe both output futures right away, so a decoding failure cannot
  // surface as an unhandled asynchronous error while the exit code is still
  // awaited — or never awaited, on the timeout path. The awaits below still
  // propagate the error on normal completion.
  unawaited(stdOut.then<void>((_) {}, onError: (_) {}));
  unawaited(stdErr.then<void>((_) {}, onError: (_) {}));

  final exitCodeFuture = process.exitCode;
  final int exitCode;
  if (timeout == null) {
    exitCode = await exitCodeFuture;
  } else {
    try {
      exitCode = await exitCodeFuture.timeout(timeout);
    } on TimeoutException {
      process.kill(io.ProcessSignal.sigkill);
      // Wait for the killed process to exit, so that it does not linger.
      await exitCodeFuture;
      rethrow;
    }
  }

  return io.ProcessResult(process.pid, exitCode, await stdOut, await stdErr);
}

/// This class makes it easy to swap out the implementation of the some ADB
/// commands.
class AdbInternals {
  /// Creates a new [AdbInternals] instance.
  const AdbInternals({this.readyTimeout = const Duration(minutes: 2)});

  /// How long to wait for the ADB server or a device service before throwing
  /// [AdbTimeout].
  final Duration readyTimeout;

  /// Calls `adb devices` and returns its stdout.
  Future<String> devices() async {
    final result = await io.Process.run('adb', ['devices'], runInShell: true);

    if (result.stdErr.isNotEmpty) {
      if (result.stdErr.contains(AdbDaemonNotRunning.trigger)) {
        throw AdbDaemonNotRunning(message: result.stdErr);
      }

      throw Exception(result.stdErr);
    }

    return result.stdOut;
  }

  /// Ensures that the ADB server is running.
  Future<void> ensureServerRunning() async {
    try {
      await io.Process.run('adb', []);
    } on io.ProcessException catch (err) {
      throw AdbExecutableNotFound(message: err.message);
    }
    await waitUntilReady('The ADB server', () async {
      final result = await io.Process.run('adb', [
        'start-server',
      ], runInShell: true);
      return !result.stdErr.contains(AdbDaemonNotRunning.trigger);
    }, timeout: readyTimeout);
  }

  /// Ensures that the `activity` service is running on the device.
  Future<void> ensureActivityServiceRunning({required String? device}) =>
      _waitForService(
        'activity: [android.app.IActivityManager]',
        name: 'activity',
        device: device,
      );

  /// Ensures that the `package` service is running on the device.
  Future<void> ensurePackageServiceRunning({required String? device}) =>
      _waitForService(
        'package: [android.content.pm.IPackageManager]',
        name: 'package',
        device: device,
      );

  Future<void> _waitForService(
    String trigger, {
    required String name,
    required String? device,
  }) => waitUntilReady(
    'The $name service on ${device ?? 'the device'}',
    () async {
      final result = await io.Process.run('adb', [
        if (device != null) ...['-s', device],
        'shell',
        'service',
        'list',
      ], runInShell: true);
      return result.stdOut.contains(trigger);
    },
    timeout: readyTimeout,
  );
}
