import 'package:ansi_styles/ansi_styles.dart';

/// Removes terminal colors from [value].
///
/// Most lines have none, so the scan for an escape byte is worth it before
/// handing the string to a regex.
String stripAnsi(String value) =>
    value.contains('\x1B') ? AnsiStyles.strip(value) : value;

final _hitTestableNote = RegExp(r' \(considering only hit-testable [^)]*\)');

/// A step's action without the note Flutter adds to every hit-testable finder.
String stepLabel(String action) =>
    stripAnsi(action).replaceAll(_hitTestableNote, '');

/// Matches a `#0`-style stack frame.
final stackFramePattern = RegExp(r'^\s*#\d+\s');

/// Splits a failure message into its human-readable part and its stack frames.
///
/// Everything from the first `#0`-style frame onwards is a frame, including the
/// `<asynchronous suspension>` markers between them.
(String, List<String>) splitException(String error) {
  final lines = error.trimRight().split('\n');
  final firstFrame = lines.indexWhere(stackFramePattern.hasMatch);
  if (firstFrame == -1) {
    return (lines.join('\n').trim(), const []);
  }

  final message = lines.sublist(0, firstFrame);
  // The frames carry their own label, so Flutter's lead-in is just noise.
  while (message.isNotEmpty &&
      (message.last.trim().isEmpty ||
          message.last.trim() ==
              'When the exception was thrown, this was the stack:')) {
    message.removeLast();
  }

  return (message.join('\n').trim(), lines.sublist(firstFrame));
}

/// One line saying what went wrong, from the [message] of an exception.
///
/// Flutter opens the message with a `══╡ EXCEPTION CAUGHT … ╞══` banner and a
/// "The following X was thrown …:" sentence, and wraps it at ~65 columns, so
/// the first line alone says nothing.
String exceptionSummary(String message) {
  final summary = message
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('══'))
      .join(' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceFirst(RegExp(r'^The following .+? was thrown [^:]*:\s*'), '')
      .trim();
  return summary.isEmpty ? 'Exception' : summary;
}
