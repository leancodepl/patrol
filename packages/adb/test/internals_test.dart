import 'dart:async';
import 'dart:io';

import 'package:adb/adb.dart';
import 'package:adb/src/internals.dart';
import 'package:test/test.dart';

void main() {
  group('waitUntilReady', () {
    test('returns once the check passes', () async {
      var checks = 0;

      await waitUntilReady(
        'The service',
        () async => ++checks == 3,
        timeout: const Duration(seconds: 5),
        interval: Duration.zero,
      );

      expect(checks, 3);
    });

    test('gives up with AdbTimeout when the check never passes', () async {
      await expectLater(
        waitUntilReady(
          'The package service on emulator-5554',
          () async => false,
          timeout: const Duration(milliseconds: 50),
          interval: const Duration(milliseconds: 10),
        ),
        throwsA(
          isA<AdbTimeout>().having(
            (e) => e.message,
            'message',
            contains('The package service on emulator-5554'),
          ),
        ),
      );
    });

    test('gives up while a check is still pending', () async {
      await expectLater(
        waitUntilReady(
          'The package service',
          () => Completer<bool>().future,
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<AdbTimeout>()),
      );
    });
  });

  group('runProcessToCompletion', () {
    Future<String> writeScript(String source) async {
      final dir = await Directory.systemTemp.createTemp('adb_test_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/script.dart');
      await file.writeAsString(source);
      return file.path;
    }

    test('returns output and exit code of a process that exits', () async {
      final script = await writeScript('''
import 'dart:io';

void main() {
  stdout.writeln('hello');
  stderr.writeln('oops');
  exitCode = 3;
}
''');

      final result = await runProcessToCompletion(Platform.resolvedExecutable, [
        script,
      ]);

      expect(result.exitCode, 3);
      expect(result.stdout, contains('hello'));
      expect(result.stderr, contains('oops'));
    });

    test('returns result when a timeout is set but not reached', () async {
      final script = await writeScript('''
import 'dart:io';

void main() {
  stdout.writeln('done');
}
''');

      final result = await runProcessToCompletion(Platform.resolvedExecutable, [
        script,
      ], timeout: const Duration(minutes: 1));

      expect(result.exitCode, 0);
      expect(result.stdout, contains('done'));
    });

    test('kills the process and throws TimeoutException on timeout', () async {
      final script = await writeScript('''
import 'dart:io';

void main() {
  sleep(const Duration(minutes: 5));
}
''');

      final stopwatch = Stopwatch()..start();
      await expectLater(
        runProcessToCompletion(Platform.resolvedExecutable, [
          script,
        ], timeout: const Duration(milliseconds: 200)),
        throwsA(isA<TimeoutException>()),
      );

      // The process sleeps for 5 minutes; finishing quickly proves it was
      // killed rather than waited out.
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 30)));
    });

    test(
      'kills the timed-out process itself, not just a shell around it',
      () async {
        final script = await writeScript('''
import 'dart:io';

void main(List<String> args) {
  File(args[0]).writeAsStringSync(pid.toString());
  sleep(const Duration(minutes: 5));
}
''');

        final pidFile = File('${File(script).parent.path}/pid.txt');
        await expectLater(
          runProcessToCompletion(Platform.resolvedExecutable, [
            script,
            pidFile.path,
          ], timeout: const Duration(seconds: 2)),
          throwsA(isA<TimeoutException>()),
        );

        // The child writes its pid before sleeping, so it must exist by now.
        // The process behind that pid has to be gone: with runInShell, only
        // the shell would be killed and the real process would keep running.
        expect(pidFile.existsSync(), isTrue);
        final childPid = int.parse(await pidFile.readAsString());
        expect(Process.killPid(childPid), isFalse);
      },
    );

    test('malformed output raises no unhandled error on timeout', () async {
      final script = await writeScript('''
import 'dart:io';

Future<void> main() async {
  stdout.add([0xFF]);
  await stdout.flush();
  sleep(const Duration(minutes: 5));
}
''');

      await expectLater(
        runProcessToCompletion(Platform.resolvedExecutable, [
          script,
        ], timeout: const Duration(seconds: 2)),
        throwsA(isA<TimeoutException>()),
      );
    });

    test(
      'malformed output still surfaces as an error on normal completion',
      () async {
        final script = await writeScript('''
import 'dart:io';

Future<void> main() async {
  stdout.add([0xFF]);
  await stdout.flush();
}
''');

        await expectLater(
          runProcessToCompletion(Platform.resolvedExecutable, [script]),
          throwsA(isA<FormatException>()),
        );
      },
    );
  });
}
