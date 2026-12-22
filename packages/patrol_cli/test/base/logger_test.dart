import 'dart:async';
import 'dart:io' as io;

import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:test/test.dart';

class _Out extends Fake implements io.Stdout {
  _Out(this.printed);

  final StringBuffer printed;

  @override
  void write(Object? object) => printed.write(object);

  @override
  void writeln([Object? object = '']) => printed.writeln(object);
}

void main() {
  late StringBuffer printed;
  late Logger logger;

  setUp(() {
    printed = StringBuffer();
    logger = io.IOOverrides.runZoned(
      Logger.new,
      stdout: () => _Out(printed),
      stderr: () => _Out(printed),
    );
  });

  test('prints at once when nothing holds the output', () {
    logger.info('one');

    expect(printed.toString(), 'one\n');
  });

  test('queues output from hold until release, in order', () {
    logger
      ..hold()
      ..info('one')
      ..warn('two')
      ..write('three');
    expect(printed.toString(), isEmpty);

    logger.release();

    expect(printed.toString(), contains('one\n'));
    expect(
      printed.toString().indexOf('one'),
      lessThan(printed.toString().indexOf('[WARN] two')),
    );
    expect(printed.toString(), endsWith('three'));
  });

  test('writeThrough prints while the output is held', () {
    logger
      ..hold()
      ..info('queued')
      ..writeThrough('drawn');

    expect(printed.toString(), 'drawn');
    logger.release();
    expect(printed.toString(), 'drawnqueued\n');
  });

  test('keeps the level filter for held output', () {
    logger
      ..hold()
      ..detail('hidden at info level')
      ..release();

    expect(printed.toString(), isEmpty);
  });

  test('routeStdout sends stdout writes through the held queue', () async {
    final lines = StreamController<String>();
    logger
      ..routeStdout(() {
        lines.stream.listen((line) => io.stdout.write(line));
      })
      ..info('one')
      ..hold();
    lines.add('two');
    await pumpEventQueue();
    logger.info('three');
    expect(printed.toString(), 'one\n');

    logger.release();
    expect(printed.toString(), 'one\ntwothree\n');
  });

  test('routeStdout prints logger output inside the zone once', () {
    logger.routeStdout(() => logger.info('one'));

    expect(printed.toString(), 'one\n');
  });
}
