import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'exceptions.dart';
import 'extensions.dart';
import 'internals.dart';

/// Provides Dart interface for common Android Debug Bridge features.
///
/// See also:
///  * https://developer.android.com/studio/command-line/adb
class Adb {
  /// Creates a new [Adb] instance.
  ///
  /// [readyTimeout] bounds each wait for the ADB server or a device service,
  /// which then throws [AdbTimeout]. It applies when [adbInternals] is not
  /// given.
  Adb({
    AdbInternals? adbInternals,
    Duration readyTimeout = const Duration(minutes: 2),
  }) : _adbInternals = adbInternals ?? AdbInternals(readyTimeout: readyTimeout);

  /// Initializes this [Adb] instance.
  ///
  /// If the ADB daemon is not running, it will be started.
  Future<void> init() async {
    await _adbInternals.ensureServerRunning();
  }

  final AdbInternals _adbInternals;

  /// Installs the APK file (which has to be on [path]) to the attached device.
  ///
  /// If there is more than 1 device attached, decide which one to use by
  /// passing [device].
  ///
  /// Waits for the package service to start up before proceeding with
  /// installation.
  ///
  /// Throws if there are no devices attached.
  Future<io.ProcessResult> install(String path, {String? device}) async {
    await _adbInternals.ensureServerRunning();
    await _adbInternals.ensurePackageServiceRunning(device: device);
    await _adbInternals.ensureActivityServiceRunning(device: device);

    final result = await io.Process.run('adb', [
      if (device != null) ...['-s', device],
      'install',
      path,
    ], runInShell: true);

    if (result.stdErr.isNotEmpty) {
      _handleAdbExceptions(result.stdErr);

      throw Exception(result.stdErr);
    }

    return result;
  }

  /// Uninstalls the app identified by [packageName] from the the attached
  /// device.
  ///
  /// If there is more than 1 device attached, decide which one to use by
  /// passing [device].
  ///
  /// If [timeout] is given and the uninstall does not finish in time, the
  /// `adb` process is killed and [AdbTimeout] is thrown. If [timeout] is not
  /// given, this waits for the uninstall to finish, however long it takes.
  ///
  /// Thorws if there are no devices attached.
  Future<io.ProcessResult> uninstall(
    String packageName, {
    String? device,
    Duration? timeout,
  }) async {
    await _adbInternals.ensureServerRunning();
    await _adbInternals.ensurePackageServiceRunning(device: device);
    await _adbInternals.ensureActivityServiceRunning(device: device);

    final io.ProcessResult result;
    try {
      result = await runProcessToCompletion(
        'adb',
        [
          if (device != null) ...['-s', device],
          'uninstall',
          packageName,
        ],
        runInShell: true,
        timeout: timeout,
      );
    } on TimeoutException {
      // A timeout can only occur when [timeout] is not null.
      throw AdbTimeout(
        message:
            '`adb uninstall $packageName` did not finish after '
            '${timeout!.inSeconds} s and was killed',
      );
    }

    if (result.stdErr.isNotEmpty) {
      _handleAdbExceptions(result.stdErr);

      throw Exception(result.stdErr);
    }

    return result;
  }

  /// Pulls a file or directory from [source] on the device to [destination] on
  /// the host.
  ///
  /// If there is more than 1 device attached, decide which one to use by
  /// passing [device].
  ///
  /// Returns the raw result for the caller to handle; does not throw on a
  /// non-zero exit, so best-effort callers can inspect the outcome themselves.
  Future<io.ProcessResult> pull({
    required String source,
    required String destination,
    String? device,
  }) async {
    await _adbInternals.ensureServerRunning();

    return io.Process.run('adb', [
      if (device != null && device.isNotEmpty) ...['-s', device],
      'pull',
      source,
      destination,
    ], runInShell: true);
  }

  /// Removes [path] on the device via `adb shell rm`. Pass [recursive] to add
  /// `-rf`.
  ///
  /// If there is more than 1 device attached, decide which one to use by
  /// passing [device].
  ///
  /// Returns the raw result for the caller to handle; does not throw on a
  /// non-zero exit.
  Future<io.ProcessResult> remove(
    String path, {
    String? device,
    bool recursive = false,
  }) async {
    await _adbInternals.ensureServerRunning();

    return io.Process.run('adb', [
      if (device != null && device.isNotEmpty) ...['-s', device],
      'shell',
      'rm',
      if (recursive) '-rf',
      path,
    ], runInShell: true);
  }

  /// Sets up port forwarding on the attached device. Returns a function that
  /// stops the port forwarding when called.
  ///
  /// If there is more than 1 device attached, decide which one to use by
  /// passing [device].
  ///
  /// Throws if there are no devices attached.
  ///
  /// See also:
  ///  * https://developer.android.com/studio/command-line/adb#forwardports
  Future<Future<void> Function()> forwardPorts({
    required int fromHost,
    required int toDevice,
    String? device,
    String protocol = 'tcp',
  }) async {
    await _adbInternals.ensureServerRunning();

    final result = await io.Process.run('adb', [
      if (device != null) ...['-s', device],
      'forward',
      '$protocol:$fromHost',
      '$protocol:$toDevice',
    ], runInShell: true);

    if (result.stdErr.isNotEmpty) {
      _handleAdbExceptions(result.stdErr);

      throw Exception(result.stdErr);
    }

    return () async {
      final result = await io.Process.run('adb', [
        if (device != null) ...['-s', device],
        'forward',
        '--remove',
        '$protocol:$fromHost',
      ], runInShell: true);

      if (result.stdErr.isNotEmpty) {
        _handleAdbExceptions(result.stdErr);

        throw Exception(result.stdErr);
      }
    };
  }

  /// Returns a parsed result of `adb forward --list` command.
  Future<AdbForwardList> getForwardedPorts() async {
    await _adbInternals.ensureServerRunning();

    final output = await io.Process.run('adb', [
      'forward',
      '--list',
    ], runInShell: true);

    if (output.stdErr.isNotEmpty) {
      _handleAdbExceptions(output.stdErr);

      throw Exception(output.stdErr);
    }

    return AdbForwardList.parse(output.stdout as String);
  }

  /// Runs instrumentation test specified by [packageName] and [intentClass] on
  /// the attached device.
  ///
  /// If there is more than 1 device attached, decide which one to use by
  /// passing [device].
  ///
  /// Throws if there are no devices attached.
  ///
  /// See also:
  ///  * https://developer.android.com/studio/test/command-line#run-tests-with-adb
  Future<io.Process> instrument({
    required String packageName,
    required String intentClass,
    String? device,
    Map<String, String> arguments = const {},
  }) async {
    await _adbInternals.ensureServerRunning();
    await _adbInternals.ensurePackageServiceRunning(device: device);
    await _adbInternals.ensureActivityServiceRunning(device: device);

    final process = await io.Process.start('adb', [
      if (device != null) ...['-s', device],
      'shell',
      'am',
      'instrument',
      '-w',
      for (final arg in arguments.entries) ...['-e', arg.key, arg.value],
      '$packageName/$intentClass',
    ], runInShell: true);

    return process;
  }

  /// Returns process that listen for adb logs.
  Future<io.Process> logcat({
    String? device,
    Map<String, String> arguments = const {},
    String? filter,
  }) async {
    await _adbInternals.ensureServerRunning();

    final process = await io.Process.start('adb', [
      if (device != null) ...['-s', device],
      'shell',
      'logcat',
      for (final arg in arguments.entries) ...[arg.key, arg.value],
      ?filter,
    ], runInShell: true);

    return process;
  }

  /// Returns the list of currently attached devices.
  ///
  /// See also:
  ///  * https://developer.android.com/studio/command-line/adb#devicestatus
  Future<List<String>> devices() async {
    await _adbInternals.ensureServerRunning();

    final stdOut = await _adbInternals.devices();

    final lines = stdOut.split('\n')
      ..removeAt(0)
      ..removeWhere((element) => element.trim().isEmpty);

    final devices = <String>[];
    for (final line in lines) {
      final parts = line.trim().split('\t');

      if (parts.isEmpty) {
        continue;
      }

      devices.add(parts.first);
    }

    return devices;
  }

  void _handleAdbExceptions(String stdErr) {
    if (stdErr.contains(AdbDaemonNotRunning.trigger)) {
      throw AdbDaemonNotRunning(message: stdErr);
    }

    if (stdErr.contains(AdbInstallFailedUpdateIncompatible.trigger)) {
      throw AdbInstallFailedUpdateIncompatible(message: stdErr);
    }

    if (stdErr.contains(AdbDeleteFailedInternalError.trigger)) {
      throw AdbDeleteFailedInternalError(message: stdErr);
    }
  }
}

/// Represents a parsed result of adb forward --list command.
extension type AdbForwardList._(Map<String, Map<int, int>> map) {
  /// Parses the output of `adb forward --list` command into a map.
  AdbForwardList.parse(String adbForwardOutput) : map = {} {
    final nonEmptyLines = const LineSplitter()
        .convert(adbForwardOutput)
        .where((line) => line.isNotEmpty);
    for (final line in nonEmptyLines) {
      final parts = line.split(' ');
      final device = parts[0];
      final hostPort = int.parse(parts[1].split(':')[1]);
      final devicePort = int.parse(parts[2].split(':')[1]);
      if (map[device] case final deviceMap?) {
        deviceMap[hostPort] = devicePort;
      } else {
        map[device] = {hostPort: devicePort};
      }
    }
  }

  /// Returns port mapping for a device with the specified id.
  Map<int, int> getMappedPortsForDevice(String deviceId) {
    return map[deviceId] ?? {};
  }
}
