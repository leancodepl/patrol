import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:ci/ci.dart' as ci;
import 'package:dispose_scope/dispose_scope.dart';
import 'package:meta/meta.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/interactive_prompts.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/base/process.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:process/process.dart';

class DeviceFinder {
  DeviceFinder({
    required this._processManager,
    required DisposeScope parentDisposeScope,
    required this._logger,
    bool Function()? isCI,
  }) : _disposeScope = DisposeScope(),
       _isCI = isCI ?? (() => ci.isCI) {
    _disposeScope.disposedBy(parentDisposeScope);
  }

  final ProcessManager _processManager;
  final DisposeScope _disposeScope;
  final Logger _logger;
  final bool Function() _isCI;

  Future<List<Device>> getAttachedDevices({
    required FlutterCommand flutterCommand,
  }) async {
    final output = await _getCommandOutput(flutterCommand: flutterCommand);
    final jsonOutput = jsonDecode(output) as List<dynamic>;

    final devices = <Device>[];
    for (final deviceJson in jsonOutput) {
      deviceJson as Map<String, dynamic>;

      final targetPlatform = TargetPlatformX.tryFromString(
        deviceJson['targetPlatform'] as String,
      );
      if (targetPlatform == null) {
        continue;
      }

      devices.add(
        Device(
          name: deviceJson['name'] as String,
          id: deviceJson['id'] as String,
          targetPlatform: targetPlatform,
          real: !(deviceJson['emulator'] as bool),
          sdk: deviceJson['sdk'] as String?,
        ),
      );
    }

    return devices;
  }

  Future<List<Device>> find(
    List<String> devices, {
    required FlutterCommand flutterCommand,
  }) async {
    final attachedDevices = await getAttachedDevices(
      flutterCommand: flutterCommand,
    );

    return findDevicesToUse(
      attachedDevices: attachedDevices,
      wantDevices: devices,
    );
  }

  /// Transforms device names into [Device] objects.
  ///
  /// ### Edge cases
  ///
  /// * Throws if no devices are attached.
  ///
  /// * Shows interactive device selection if multiple devices are attached,
  ///   [wantDevices] is empty, and running in an interactive terminal.
  ///
  /// * Returns the first attached device if [wantDevices] is empty and not
  ///   in an interactive environment. Linux desktop devices come last, so a
  ///   Linux host keeps defaulting to Chrome (Flutter lists Linux first).
  ///
  /// * Returns all attached devices if [wantDevices] contains a single element
  ///   `'all'`.
  ///
  /// * Throws if any of the [wantDevices] isn't attached.
  @visibleForTesting
  List<Device> findDevicesToUse({
    required List<Device> attachedDevices,
    required List<String> wantDevices,
  }) {
    // sanitize device names
    for (var i = 0; i < wantDevices.length; i++) {
      wantDevices[i] = wantDevices[i].trim();
    }

    if (attachedDevices.isEmpty) {
      throwToolExit('No devices attached');
    }

    if (wantDevices.isEmpty) {
      // Flutter lists the Linux desktop before Chrome. Put it last, so that
      // adding Linux support doesn't change the default device of web users.
      final candidates = [
        ...attachedDevices.where(
          (d) => d.targetPlatform != TargetPlatform.linux,
        ),
        ...attachedDevices.where(
          (d) => d.targetPlatform == TargetPlatform.linux,
        ),
      ];

      // Check if we should show interactive device selection
      if (candidates.length > 1 && _shouldShowInteractiveSelection()) {
        final selectedDevice = _promptForDeviceSelection(candidates);
        if (selectedDevice == null) {
          throwToolExit('Device selection was cancelled');
        }
        return [selectedDevice];
      }

      return [_useFirst(candidates)];
    }

    if (wantDevices.contains('all')) {
      if (wantDevices.length != 1) {
        throwToolExit("No other devices can be specified when using 'all'");
      }

      return attachedDevices;
    }

    final attachedDevicesSet = attachedDevices.toSet();

    for (final wantDevice in wantDevices) {
      bool predicate(Device attachedDevice) {
        return attachedDevice.id == wantDevice ||
            attachedDevice.name == wantDevice;
      }

      if (!attachedDevicesSet.any(predicate)) {
        throwToolExit('Device $wantDevice is not attached');
      }
    }

    bool predicate(Device attachedDevice) {
      return wantDevices.contains(attachedDevice.id) ||
          wantDevices.contains(attachedDevice.name);
    }

    return attachedDevices.where(predicate).toList();
  }

  Future<String> _getCommandOutput({
    required FlutterCommand flutterCommand,
  }) async {
    final killed = Completer<void>();
    final process = await _processManager.start([
      flutterCommand.executable,
      ...flutterCommand.arguments,
      '--no-version-check',
      '--suppress-analytics',
      'devices',
      '--machine',
    ], runInShell: true);
    // `flutter` has exit code 0 on SIGINT.
    process.disposedByTree(_disposeScope, onKill: killed.complete);

    var output = '';
    final errors = <String>[];
    final stdoutDone = Completer<void>();
    final stderrDone = Completer<void>();
    process
        .listenStdOut((line) => output += line, onDone: stdoutDone.complete)
        .disposedBy(_disposeScope);
    process
        .listenStdErr(errors.add, onDone: stderrDone.complete)
        .disposedBy(_disposeScope);
    // The exit code can arrive before the last of the output. A kill cancels
    // both listeners, so their done callbacks never run.
    final exitCode = await process.exitCode;
    await Future.any([
      Future.wait([stdoutDone.future, stderrDone.future]),
      killed.future,
    ]);
    if (exitCode != 0) {
      throwToolExit(
        [
          '`$flutterCommand devices` exited with code $exitCode',
          ...errors,
        ].join('\n'),
      );
    } else if (killed.isCompleted) {
      throwToolInterrupted('`$flutterCommand devices` was interrupted');
    } else {
      return output;
    }
  }

  /// Determines if interactive device selection should be shown.
  ///
  /// Returns true if:
  /// - We have a terminal (stdin.hasTerminal)
  /// - Not running in CI environment
  bool _shouldShowInteractiveSelection() {
    return io.stdin.hasTerminal && !_isCI();
  }

  Device _useFirst(List<Device> candidates) {
    final firstDevice = candidates.first;
    _logger.info(
      'No device specified, using the first one (${firstDevice.name})',
    );
    return firstDevice;
  }

  /// Prompts the user to select a device from the list of attached devices.
  ///
  /// Returns the selected device or null if the user cancels.
  Device? _promptForDeviceSelection(List<Device> attachedDevices) {
    try {
      final prompts = InteractivePrompts(logger: _logger);

      final selectedIndex = prompts.selectFromList<Device>(
        prompt: 'Multiple devices found. Please choose one:',
        options: attachedDevices,
        displayFunction: (device) => '${device.name} (${device.id})',
        cancelMessage: 'Cancel and exit',
      );

      if (selectedIndex == null) {
        return null;
      }

      final selectedDevice = attachedDevices[selectedIndex];
      _logger.info(
        'Selected device: ${selectedDevice.name} (${selectedDevice.id})',
      );
      return selectedDevice;
    } on NoInputException {
      // On macOS Dart reports /dev/null as a terminal.
      return _useFirst(attachedDevices);
    } catch (err) {
      _logger.detail('Interactive device selection failed: $err');
      return null;
    }
  }
}

class Device {
  const Device({
    required this.name,
    required this.id,
    required this.targetPlatform,
    required this.real,
    this.sdk,
  });

  /// The [Device] that `patrol test` bundles for [name], letting the caller
  /// skip looking up a matching real device. Returns null if [name] isn't
  /// bundled for `patrol test`.
  static Device? bundledForTest(String name) =>
      _testBundledDevices[name.trim().toLowerCase()];

  final String name;
  final String id;
  final TargetPlatform targetPlatform;
  final bool real;

  /// OS name and version as reported by `flutter devices`, e.g. `iOS 26.3
  /// 23D127` or `com.apple.CoreSimulator.SimRuntime.iOS-16-2`.
  final String? sdk;

  String get description {
    switch (targetPlatform) {
      case TargetPlatform.android:
        if (platformDescription.isEmpty) {
          return id;
        } else {
          return '$platformDescription $id';
        }
      case TargetPlatform.iOS:
        return '$platformDescription $name';
      case TargetPlatform.macOS || TargetPlatform.linux:
        return '$platformDescription $name';
      case TargetPlatform.web:
        return '$platformDescription $name';
      case TargetPlatform.windows:
        return '$platformDescription $name';
    }
  }

  String get platformDescription {
    switch (targetPlatform) {
      case TargetPlatform.android:
        return real ? 'device' : '';
      case TargetPlatform.iOS:
        return real ? 'device' : 'simulator';
      case TargetPlatform.macOS || TargetPlatform.linux:
        return 'desktop';
      case TargetPlatform.web:
        return 'browser';
      case TargetPlatform.windows:
        return 'desktop';
    }
  }
}

const _testBundledDevices = {
  'chrome': Device(
    name: 'Chrome',
    id: 'chrome',
    targetPlatform: TargetPlatform.web,
    real: true,
  ),
};

/// The port the native automator listens on unless a run says otherwise.
const defaultTestServerPort = 8081;

enum TargetPlatform { iOS, android, macOS, web, windows, linux }

extension TargetPlatformX on TargetPlatform {
  /// Maps a `targetPlatform` of `flutter devices --machine` to the platform
  /// Patrol runs on, or `null` if Patrol doesn't support it.
  static TargetPlatform? tryFromString(String platform) {
    if (platform == 'ios') {
      return TargetPlatform.iOS;
    } else if (platform.startsWith('android-')) {
      return TargetPlatform.android;
    } else if (platform == 'darwin') {
      return TargetPlatform.macOS;
    } else if (platform == 'web-javascript') {
      return TargetPlatform.web;
    } else if (platform == 'windows' || platform.startsWith('windows-')) {
      return TargetPlatform.windows;
    } else if (platform.startsWith('linux-')) {
      // `linux-x64` or `linux-arm64`
      return TargetPlatform.linux;
    }
    return null;
  }
}
