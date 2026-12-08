import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:dispose_scope/dispose_scope.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/crossplatform/log_reader_output.dart';
import 'package:patrol_log/patrol_log_reader.dart';
import 'package:test/test.dart';

class _Out extends Fake implements io.Stdout {
  _Out(this.printed);

  final StringBuffer printed;

  @override
  void write(Object? object) => printed.write(object);

  @override
  void writeln([Object? object = '']) => printed.writeln(object);
}

String _line(Map<String, Object?> json) => 'PATROL_LOG ${jsonEncode(json)}';

void main() {
  test('a held logger also holds the line clears of the log reader', () async {
    final printed = StringBuffer();
    final logger = io.IOOverrides.runZoned(
      Logger.new,
      stdout: () => _Out(printed),
      stderr: () => _Out(printed),
    );
    final lines = StreamController<String>();
    PatrolLogReader(
      scope: DisposeScope(),
      listenStdOut: (onData, {onError, onDone, cancelOnError}) =>
          lines.stream.listen(onData),
      log: logger.info,
      reportPath: '',
      showFlutterLogs: false,
      hideTestSteps: false,
      clearTestSteps: true,
    ).listenThrough(logger);
    final timestamp = DateTime(2026).toIso8601String();

    lines.add(
      _line({
        'type': 'test',
        'name': 'a test',
        'status': 'start',
        'timestamp': timestamp,
      }),
    );
    await pumpEventQueue();
    final beforeHold = printed.toString();
    logger.hold();
    for (final status in ['start', 'success']) {
      lines.add(
        _line({
          'type': 'step',
          'action': 'tap',
          'status': status,
          'timestamp': timestamp,
        }),
      );
    }
    await pumpEventQueue();
    expect(printed.toString(), beforeHold);

    logger.release();
    final released = printed.toString().substring(beforeHold.length);
    expect(released, contains('\x1B[A\x1B[K'));
    expect(
      released.indexOf('\x1B[A\x1B[K'),
      greaterThan(released.indexOf('tap')),
      reason: 'the clear follows the start line it erases',
    );
  });
}
