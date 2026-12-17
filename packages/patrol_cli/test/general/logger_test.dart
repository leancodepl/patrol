import 'dart:io' as io;

import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:test/test.dart';

class _FakeStdout extends Fake implements io.Stdout {
  final buffer = StringBuffer();

  @override
  bool get supportsAnsiEscapes => false;

  @override
  bool get hasTerminal => false;

  @override
  void write(Object? object) => buffer.write(object);

  @override
  void writeln([Object? object = '']) => buffer.writeln(object);
}

void main() {
  group('Logger log file', () {
    late FileSystem fs;
    late File logFile;
    late _FakeStdout stdout;
    late _FakeStdout stderr;

    setUp(() {
      fs = MemoryFileSystem.test();
      logFile = fs.file('/project/build/patrol.log');
      stdout = _FakeStdout();
      stderr = _FakeStdout();
    });

    T withFakeStdio<T>(T Function() body) {
      return io.IOOverrides.runZoned(
        body,
        stdout: () => stdout,
        stderr: () => stderr,
      );
    }

    test('writes every message, including ones hidden by the level', () {
      withFakeStdio(() {
        Logger()
          ..startLogFile(logFile, header: 'patrol test')
          ..info('info message')
          ..detail('detail message')
          ..success('success message')
          ..warn('warn message')
          ..warn('untagged warn message', tag: '')
          ..err('err message')
          ..alert('alert message')
          ..write('written ')
          ..write('without newline\n')
          ..stopLogFile();
      });

      expect(logFile.readAsLinesSync(), [
        'patrol test',
        'info message',
        'detail message',
        'success message',
        '[WARN] warn message',
        'untagged warn message',
        'err message',
        'alert message',
        'written without newline',
      ]);
      expect(stdout.buffer.toString(), isNot(contains('detail message')));
    });

    test('writes the lines of a task', () {
      withFakeStdio(() {
        final logger = Logger()..startLogFile(logFile);
        logger.task('Building app').complete();
        logger.task('Running tests').fail('Tests failed');
        logger.stopLogFile();
      });

      final lines = logFile.readAsLinesSync();
      expect(lines, hasLength(4));
      expect(lines[0], '• Building app...');
      expect(lines[1], startsWith('✓ Building app ('));
      expect(lines[2], '• Running tests...');
      expect(lines[3], startsWith('✗ Tests failed ('));
    });

    test('strips ANSI escape codes', () {
      withFakeStdio(() {
        Logger()
          ..startLogFile(logFile)
          ..info('\x1B[32mgreen\x1B[0m and \x1B[1;31mbold red\x1B[0m')
          ..stopLogFile();
      });

      expect(logFile.readAsStringSync(), 'green and bold red\n');
    });

    test('replaces the contents of the previous run', () {
      logFile
        ..createSync(recursive: true)
        ..writeAsStringSync('previous run\n');

      withFakeStdio(() {
        Logger()
          ..startLogFile(logFile)
          ..info('this run')
          ..stopLogFile();
      });

      expect(logFile.readAsStringSync(), 'this run\n');
    });

    test('stops writing after stopLogFile', () {
      withFakeStdio(() {
        final logger = Logger()..startLogFile(logFile);
        expect(logger.logFile, logFile);

        logger
          ..info('before stop')
          ..stopLogFile()
          ..info('after stop');
        expect(logger.logFile, isNull);
      });

      expect(logFile.readAsStringSync(), 'before stop\n');
      expect(stdout.buffer.toString(), contains('after stop'));
    });

    test('keeps logging to the console when the file cannot be opened', () {
      // A file where the build directory should be makes it impossible to
      // create the log file.
      fs.file('/project/build')
        ..createSync(recursive: true)
        ..writeAsStringSync('not a directory');

      withFakeStdio(() {
        final logger = Logger()..startLogFile(logFile);
        expect(logger.logFile, isNull);

        logger.info('still printed');
      });

      expect(stdout.buffer.toString(), contains('still printed'));
    });
  });
}
