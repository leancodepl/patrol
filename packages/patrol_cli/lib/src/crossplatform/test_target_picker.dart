import 'dart:async';
import 'dart:io' as io;

import 'package:dispose_scope/dispose_scope.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/base/terminal.dart';
import 'package:patrol_cli/src/crossplatform/test_file_chooser.dart';

/// Lets `patrol test --target` given no value choose the test files to run
/// from a tree in the terminal.
class TestTargetPicker {
  TestTargetPicker({
    required this._stdin,
    required this._terminal,
    required DisposeScope parentDisposeScope,
    required this._logger,
  }) : _disposeScope = DisposeScope() {
    _disposeScope
      ..disposedBy(parentDisposeScope)
      ..addDispose(() {
        if (_picked case final picked? when !picked.isCompleted) {
          picked.completeError(
            const ToolInterrupted('choosing test files was interrupted'),
          );
        }
      });
  }

  final Stream<List<int>> _stdin;
  final Terminal _terminal;
  final Logger _logger;
  final DisposeScope _disposeScope;
  Completer<List<String>>? _picked;

  /// Shows [testFiles] as a tree and returns the ones the user runs.
  ///
  /// Throws a [ToolExit] without an interactive terminal and when the user
  /// cancels, and a [ToolInterrupted] on Ctrl+C.
  Future<List<String>> pick(List<String> testFiles) async {
    if (!_terminal.isInteractive) {
      _failWithoutTerminal();
    }
    if (testFiles.isEmpty) {
      throwToolExit('No test files to choose from.');
    }
    if (_disposeScope.disposed) {
      throwToolInterrupted('choosing test files was interrupted');
    }

    final tree = TestTree(testFiles, multiSelect: true);
    final screen = TreeScreen(_logger);
    final picked = _picked = Completer<List<String>>();

    void onKeys(List<int> bytes) {
      for (final key in TreeKey.parse(bytes)) {
        if (picked.isCompleted) {
          return;
        }
        switch (tree.onKey(key)) {
          case TreeOutcome.redraw:
            screen.draw(tree);
          case TreeOutcome.chosen:
            picked.complete(tree.chosenFiles);
          case TreeOutcome.cancelled:
            picked.completeError(
              const ToolExit('Test file selection was cancelled'),
            );
        }
      }
    }

    void onDone() {
      if (!picked.isCompleted) {
        picked.completeError(
          const ToolExit('stdin closed before test files were chosen'),
        );
      }
    }

    final StdinModes modes;
    try {
      modes = _terminal.enableRawMode();
    } on io.StdinException catch (err, st) {
      _logger
        ..detail('Raw mode unavailable: $err')
        ..detail('$st');
      _picked = null;
      _failWithoutTerminal();
    }
    StreamSubscription<List<int>>? subscription;
    final List<String> files;
    try {
      subscription = _stdin.listen(onKeys, onDone: onDone);
      screen.draw(tree);
      files = await picked.future;
    } finally {
      // Cancelling a subscription to the process's stdin closes it, and its
      // terminal modes can then no longer be restored.
      subscription?.pause();
      screen.close();
      _terminal.restoreModes(modes);
      _picked = null;
    }
    _logger.info('Test files to run: ${files.join(', ')}');
    return files;
  }

  Never _failWithoutTerminal() => throwToolExit(
    '--target without a value lets you choose the test files in a '
    'terminal, and stdin or stdout is not one. Pass the test files to '
    '--target (-t patrol_test/app_test.dart), or run patrol test in a '
    'terminal.',
  );
}
