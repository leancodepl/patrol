import 'dart:io' as io;

import 'package:patrol_cli/src/base/logger.dart';

/// The terminal the process reads keys from and draws to.
class Terminal {
  const Terminal(this._logger);

  final Logger _logger;

  /// Whether stdin and stdout are a terminal that can redraw lines in place.
  bool get isInteractive =>
      io.stdin.hasTerminal &&
      io.stdout.hasTerminal &&
      io.stdout.supportsAnsiEscapes;

  /// Makes stdin deliver each key as it is pressed, without echoing it.
  /// Returns the modes to pass to [restoreModes].
  StdinModes enableRawMode() {
    final stdinModes = StdinModes(
      echoMode: io.stdin.echoMode,
      lineMode: io.stdin.lineMode,
    );

    // Prevents keystrokes from being printed automatically. Needs to be
    // disabled for lineMode to be disabled too.
    io.stdin.echoMode = false;

    try {
      // Causes the stdin stream to provide the input as soon as it arrives (one
      // key press at a time).
      io.stdin.lineMode = false;
    } on io.StdinException {
      _restoreEchoMode(stdinModes.echoMode);
      rethrow;
    }

    _logger.detail('Interactive shell mode enabled.');

    return stdinModes;
  }

  void restoreModes(StdinModes stdinModes) {
    // Windows allows setting echoMode only while lineMode is enabled.
    // stdin may already be closed (e.g. after Ctrl+C); the terminal is going
    // away anyway, so a failure here is harmless.
    try {
      io.stdin.lineMode = stdinModes.lineMode;
    } on io.StdinException catch (err) {
      _logger.detail('Failed to revert interactive shell mode: $err');
      return;
    }
    _restoreEchoMode(stdinModes.echoMode);

    _logger.detail('Interactive shell mode disabled.');
  }

  void _restoreEchoMode(bool echoMode) {
    try {
      io.stdin.echoMode = echoMode;
    } on io.StdinException catch (err) {
      _logger.detail('Could not restore echo mode: $err');
    }
  }
}

class StdinModes {
  StdinModes({required this.echoMode, required this.lineMode});

  final bool echoMode;
  final bool lineMode;
}
