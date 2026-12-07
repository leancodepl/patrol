import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dispose_scope/dispose_scope.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/crossplatform/flutter_tool.dart';
import 'package:patrol_cli/src/runner/flutter_command.dart';
import 'package:platform/testing.dart';
import 'package:test/test.dart';

import '../src/mocks.dart';

class _MockIOSink extends Mock implements IOSink {}

void main() {
  const flutterCommand = FlutterCommand('flutter');

  setUpAll(() => registerFallbackValue(<int>[]));

  late FlutterTool flutterTool;
  late MockProcessManager processManager;
  late MockLogger logger;
  late NativePlatform platform;
  late StreamController<List<int>> stdin;
  late DisposeScope disposeScope;

  setUp(() {
    disposeScope = DisposeScope();
    stdin = StreamController<List<int>>();
    processManager = MockProcessManager();
    logger = MockLogger();
    platform = TestNativePlatform();

    flutterTool = FlutterTool(
      logger: logger,
      parentDisposeScope: disposeScope,
      processManager: processManager,
      platform: platform,
      stdin: stdin.stream,
      onExit: () async {},
    );
  });

  /// Defaults to a process that neither prints anything nor exits.
  MockProcess stubProcess({
    List<String> stdout = const [],
    List<String> stderr = const [],
    Future<int>? exitCode,
  }) {
    final process = MockProcess();
    // No real process has this PID, so killing its tree reaches nothing else.
    when(() => process.pid).thenReturn(999999999);
    when(() => process.stdout).thenAnswer(
      (_) =>
          Stream<List<int>>.fromIterable(
            stdout.map((line) => utf8.encode('$line\n')),
          ).asyncMap((chunk) async {
            await Future<void>.delayed(const Duration(milliseconds: 40));
            return chunk;
          }),
    );
    // A process that has already exited still has its last lines in flight.
    when(() => process.stderr).thenAnswer(
      (_) =>
          Stream<List<int>>.fromIterable(
            stderr.map((line) => utf8.encode('$line\n')),
          ).asyncMap((chunk) async {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return chunk;
          }),
    );
    when(
      () => process.exitCode,
    ).thenAnswer((_) => exitCode ?? Completer<int>().future);
    when(() => processManager.start(any())).thenAnswer((_) async => process);
    // `logs` starts its process with `runInShell`, which is a separate
    // invocation as far as mocktail is concerned.
    when(
      () => processManager.start(any(), runInShell: any(named: 'runInShell')),
    ).thenAnswer((_) async => process);
    when(
      () => processManager.start(
        any(),
        workingDirectory: any(named: 'workingDirectory'),
      ),
    ).thenAnswer((_) async => process);
    when(
      () => processManager.start(
        any(),
        runInShell: any(named: 'runInShell'),
        workingDirectory: any(named: 'workingDirectory'),
      ),
    ).thenAnswer((_) async => process);
    return process;
  }

  group('FlutterTool', () {
    test('attach runs in the project, not in the process directory', () async {
      final process = MockProcess();
      when(
        () => process.stdout,
      ).thenAnswer((_) => const Stream<List<int>>.empty());
      when(
        () => process.stderr,
      ).thenAnswer((_) => const Stream<List<int>>.empty());
      _stubStart(processManager, process);
      final inProject = FlutterTool(
        logger: MockLogger(),
        parentDisposeScope: DisposeScope(),
        processManager: processManager,
        platform: platform,
        stdin: const Stream<List<int>>.empty(),
        onExit: () async {},
        projectRoot: '/projects/app',
      );

      // attach only returns once the app is attached, which no stub does.
      unawaited(
        inProject.attach(
          flutterCommand: flutterCommand,
          deviceId: 'testDeviceId',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      verify(
        () => processManager.start(any(), workingDirectory: '/projects/app'),
      );
    });

    test(
      'hotRestart requested before attach completes is queued, then sent',
      () async {
        final process = MockProcess();
        when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
        final processStdin = _MockIOSink();
        final processStdout = StreamController<List<int>>();
        when(() => process.stdout).thenAnswer((_) => processStdout.stream);
        when(
          () => process.stderr,
        ).thenAnswer((_) => Stream<List<int>>.fromIterable([]));
        when(() => process.stdin).thenReturn(processStdin);
        when(() => processStdin.add(any())).thenReturn(null);
        when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
        when(
          () => processManager.start(any()),
        ).thenAnswer((_) async => process);

        final attach = flutterTool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'testDeviceId',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Not attached yet: previously this was silently dropped.
        flutterTool.hotRestart();
        verifyNever(() => processStdin.add(any()));

        processStdout.add(utf8.encode('Flutter run key commands.\n'));
        await attach;

        verify(() => processStdin.add('R'.codeUnits)).called(1);
        await processStdout.close();
      },
    );

    test(
      'hotRestart onCompleted fires when the restart completes, not sooner',
      () async {
        final process = MockProcess();
        when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
        final processStdin = _MockIOSink();
        final processStdout = StreamController<List<int>>();
        when(() => process.stdout).thenAnswer((_) => processStdout.stream);
        when(
          () => process.stderr,
        ).thenAnswer((_) => Stream<List<int>>.fromIterable([]));
        when(() => process.stdin).thenReturn(processStdin);
        when(() => processStdin.add(any())).thenReturn(null);
        when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
        when(
          () => processManager.start(any()),
        ).thenAnswer((_) async => process);

        final attach = flutterTool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'testDeviceId',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
        );
        processStdout.add(utf8.encode('Flutter run key commands.\n'));
        await attach;

        var completed = false;
        flutterTool.hotRestart(onCompleted: () => completed = true);
        verify(() => processStdin.add('R'.codeUnits)).called(1);
        expect(completed, isFalse);

        processStdout.add(utf8.encode('Restarted application in 1,234ms.\n'));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(completed, isTrue);
        await processStdout.close();
      },
    );

    test('reattach replaces flutter attach with one that has the new '
        'dart-defines, then hot restarts through it', () async {
      var exits = 0;
      final keys = StreamController<List<int>>();
      final tool = FlutterTool(
        logger: MockLogger(),
        parentDisposeScope: DisposeScope(),
        processManager: processManager,
        platform: platform,
        stdin: keys.stream,
        onExit: () async => exits++,
      );

      final events = <String>[];
      final firstExit = Completer<int>();
      final first = MockProcess();
      final firstStdout = StreamController<List<int>>();
      // No real process has this PID, so killing its tree reaches nothing else.
      when(() => first.pid).thenReturn(999999999);
      when(() => first.stdout).thenAnswer((_) => firstStdout.stream);
      when(() => first.stderr).thenAnswer((_) => const Stream.empty());
      when(() => first.exitCode).thenAnswer((_) => firstExit.future);
      when(first.kill).thenAnswer((_) {
        events.add('kill first');
        firstExit.complete(-15);
        return true;
      });

      final second = MockProcess();
      final secondStdin = _MockIOSink();
      final secondStdout = StreamController<List<int>>();
      when(() => second.stdout).thenAnswer((_) => secondStdout.stream);
      when(() => second.stderr).thenAnswer((_) => const Stream.empty());
      when(() => second.stdin).thenReturn(secondStdin);
      when(() => secondStdin.add(any())).thenReturn(null);
      when(() => second.exitCode).thenAnswer((_) => Completer<int>().future);

      final started = <List<String>>[];
      when(
        () => processManager.start(
          any(),
          workingDirectory: any(named: 'workingDirectory'),
        ),
      ).thenAnswer((invocation) async {
        final command = [
          for (final part
              in invocation.positionalArguments.first as List<Object>)
            '$part',
        ];
        started.add(command);
        events.add('start ${started.length}');
        return started.length == 1 ? first : second;
      });

      final attach = tool.attach(
        flutterCommand: flutterCommand,
        deviceId: 'testDeviceId',
        target: 'target',
        appId: 'appId',
        dartDefines: {'API_URL': 'one'},
        openBrowser: false,
      );
      firstStdout.add(utf8.encode('Flutter run key commands.\n'));
      await attach;

      var completed = false;
      final reattached = tool.reattach(
        dartDefines: {'API_URL': 'two'},
        onCompleted: () => completed = true,
      );
      await pumpEventQueue();
      secondStdout.add(utf8.encode('Flutter run key commands.\n'));
      await reattached;
      secondStdout.add(utf8.encode('Restarted application in 969ms.\n'));
      await pumpEventQueue();

      expect(events, ['start 1', 'kill first', 'start 2']);
      expect(
        started.last,
        containsAllInOrder(['--dart-define', 'API_URL=two']),
      );
      verify(() => secondStdin.add('R'.codeUnits)).called(1);
      expect(completed, isTrue);
      expect(exits, 0, reason: 'replacing flutter attach is not a quit');

      // The replaced process's exit is reported once its stderr drains.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(tool.attachFailure, isNull);
      tool.hotRestart();
      verify(() => secondStdin.add('R'.codeUnits)).called(1);
      await firstStdout.close();
      await secondStdout.close();
      await keys.close();
    });

    group('t', () {
      late StreamController<List<int>> keys;
      late StreamController<List<int>> processStdout;
      late FlutterTool tool;
      late List<String> switchedTo;

      setUp(() async {
        keys = StreamController<List<int>>();
        processStdout = StreamController<List<int>>();
        switchedTo = [];
        tool =
            FlutterTool(
                logger: MockLogger(),
                parentDisposeScope: DisposeScope(),
                processManager: processManager,
                platform: platform,
                stdin: keys.stream,
                onExit: () async {},
                interactiveTerminal: false,
              )
              ..testSwitcher = TestSwitcher(
                listTests: () => [
                  'patrol_test/a_test.dart',
                  'patrol_test/b_test.dart',
                ],
                switchTo: (testFile) async {
                  switchedTo.add(testFile);
                  return null;
                },
              );
        final process = MockProcess();
        when(() => process.stdout).thenAnswer((_) => processStdout.stream);
        when(
          () => process.stderr,
        ).thenAnswer((_) => Stream<List<int>>.fromIterable([]));
        when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
        when(
          () => processManager.start(any()),
        ).thenAnswer((_) async => process);

        final attach = tool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'testDeviceId',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
        );
        processStdout.add(utf8.encode('Flutter run key commands.\n'));
        await attach;
      });

      tearDown(() async {
        await processStdout.close();
        await keys.close();
      });

      test('switches to the test file whose number is typed', () async {
        keys
          ..add('t'.codeUnits)
          ..add('2'.codeUnits)
          ..add('\r'.codeUnits);
        await pumpEventQueue();

        expect(switchedTo, ['patrol_test/b_test.dart']);
      });

      test('is cancelled by any key other than a digit or Enter', () async {
        keys
          ..add('t'.codeUnits)
          ..add('2'.codeUnits)
          ..add('x'.codeUnits)
          ..add('\r'.codeUnits);
        await pumpEventQueue();

        expect(switchedTo, isEmpty);
      });

      test('ignores a number no test file has', () async {
        keys
          ..add('t'.codeUnits)
          ..add('9'.codeUnits)
          ..add('\r'.codeUnits);
        await pumpEventQueue();

        expect(switchedTo, isEmpty);
      });
    });

    test('a second q while quitting does not clean up again', () async {
      final keys = StreamController<List<int>>();
      var exits = 0;
      final tool = FlutterTool(
        logger: MockLogger(),
        parentDisposeScope: DisposeScope(),
        processManager: processManager,
        platform: platform,
        stdin: keys.stream,
        onExit: () async => exits++,
      );
      final process = MockProcess();
      final processStdout = StreamController<List<int>>();
      when(() => process.stdout).thenAnswer((_) => processStdout.stream);
      when(
        () => process.stderr,
      ).thenAnswer((_) => Stream<List<int>>.fromIterable([]));
      when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
      when(() => processManager.start(any())).thenAnswer((_) async => process);

      var quits = 0;
      final quitting = Completer<void>();
      final attach = tool.attach(
        flutterCommand: flutterCommand,
        deviceId: 'testDeviceId',
        target: 'target',
        appId: 'appId',
        dartDefines: {},
        openBrowser: false,
        onQuit: () async {
          quits++;
          await quitting.future;
        },
      );
      processStdout.add(utf8.encode('Flutter run key commands.\n'));
      await attach;

      keys
        ..add('q'.codeUnits)
        ..add('q'.codeUnits);
      await pumpEventQueue();
      quitting.complete();
      await pumpEventQueue();

      expect(quits, 1);
      expect(exits, 1);
      await processStdout.close();
      await keys.close();
    });

    test(
      'hotRestart onFailed fires when Flutter rejects the restart',
      () async {
        final process = MockProcess();
        when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
        final processStdin = _MockIOSink();
        final processStdout = StreamController<List<int>>();
        final processStderr = StreamController<List<int>>();
        when(() => process.stdout).thenAnswer((_) => processStdout.stream);
        when(() => process.stderr).thenAnswer((_) => processStderr.stream);
        when(() => process.stdin).thenReturn(processStdin);
        when(() => processStdin.add(any())).thenReturn(null);
        when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
        when(
          () => processManager.start(any()),
        ).thenAnswer((_) async => process);

        final attach = flutterTool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'testDeviceId',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
        );
        processStdout.add(utf8.encode('Flutter run key commands.\n'));
        await attach;
        processStderr.add(utf8.encode('an error from before the restart\n'));
        await Future<void>.delayed(const Duration(milliseconds: 10));

        var completed = false;
        String? failedWith;
        flutterTool.hotRestart(
          onCompleted: () => completed = true,
          onFailed: (compilerOutput) => failedWith = compilerOutput,
        );

        processStderr.add(
          utf8.encode(
            "patrol_test/b_test.dart:3:1: Error: Expected ';' after this.\n",
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        processStdout.add(
          utf8.encode('Try again after fixing the above error(s).\n'),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(
          failedWith,
          "patrol_test/b_test.dart:3:1: Error: Expected ';' after this.",
        );
        expect(completed, isFalse);

        // A later successful restart must not fire the stale callback again.
        processStdout.add(utf8.encode('Restarted application in 1,234ms.\n'));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(completed, isFalse);
        await processStdout.close();
        await processStderr.close();
      },
    );
    test('hotRestart onFailed fires for a restart reported as done before it '
        'is rejected', () async {
      final process = MockProcess();
      final processStdin = _MockIOSink();
      final processStdout = StreamController<List<int>>();
      final processStderr = StreamController<List<int>>();
      when(() => process.stdout).thenAnswer((_) => processStdout.stream);
      when(() => process.stderr).thenAnswer((_) => processStderr.stream);
      when(() => process.stdin).thenReturn(processStdin);
      when(() => processStdin.add(any())).thenReturn(null);
      when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
      when(() => processManager.start(any())).thenAnswer((_) async => process);

      final attach = flutterTool.attach(
        flutterCommand: flutterCommand,
        deviceId: 'testDeviceId',
        target: 'target',
        appId: 'appId',
        dartDefines: {},
        openBrowser: false,
      );
      processStdout.add(utf8.encode('Flutter run key commands.\n'));
      await attach;

      var completed = false;
      String? failedWith;
      flutterTool.hotRestart(
        onCompleted: () => completed = true,
        onFailed: (compilerOutput) => failedWith = compilerOutput,
      );
      processStderr.add(utf8.encode("b_test.dart:5:22: Error: Expected ';'\n"));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      processStdout.add(
        utf8.encode(
          'Restarted application in 812ms.\n'
          'Try again after fixing the above error(s).\n',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(completed, isFalse);
      expect(failedWith, "b_test.dart:5:22: Error: Expected ';'");
      await processStdout.close();
      await processStderr.close();
    });

    test(
      'hotRestart onCompleted fires at once after a compiler warning',
      () async {
        final process = MockProcess();
        final processStdin = _MockIOSink();
        final processStdout = StreamController<List<int>>();
        final processStderr = StreamController<List<int>>();
        when(() => process.stdout).thenAnswer((_) => processStdout.stream);
        when(() => process.stderr).thenAnswer((_) => processStderr.stream);
        when(() => process.stdin).thenReturn(processStdin);
        when(() => processStdin.add(any())).thenReturn(null);
        when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
        when(
          () => processManager.start(any()),
        ).thenAnswer((_) async => process);

        final attach = flutterTool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'testDeviceId',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
        );
        processStdout.add(utf8.encode('Flutter run key commands.\n'));
        await attach;

        var completed = false;
        String? failedWith;
        flutterTool.hotRestart(
          onCompleted: () => completed = true,
          onFailed: (compilerOutput) => failedWith = compilerOutput,
        );
        processStderr.add(
          utf8.encode(
            'b_test.dart:5:22: Warning: Operand of null-aware operation '
            "'?.' has type 'String' which excludes null.\n",
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        processStdout.add(utf8.encode('Restarted application in 812ms.\n'));
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(completed, isTrue);
        expect(failedWith, isNull);
        await processStdout.close();
        await processStderr.close();
      },
    );

    test('attach passes deviceId correctly', () async {
      stubProcess();

      unawaited(
        flutterTool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'testDeviceId',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
        ),
      );
      await untilCalled(() => processManager.start(any()));

      verify(() => processManager.start(any(that: contains('testDeviceId'))));
    });

    // `flutter attach` exits with a usage error on an option it does not
    // define. Check `flutter attach --help` before extending this set.
    test('attach passes only options flutter attach defines', () async {
      stubProcess();

      unawaited(
        flutterTool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'testDeviceId',
          target: 'target',
          appId: 'appId',
          debugUrl: 'http://127.0.0.1:1234/abc=/',
          dartDefines: {'key': 'value'},
          openBrowser: false,
        ),
      );
      await untilCalled(() => processManager.start(any()));

      final args =
          (verify(() => processManager.start(captureAny())).captured.single
                  as List<Object>)
              .map((arg) => arg.toString());

      expect(args.where((arg) => arg.startsWith('--')).toSet(), {
        '--no-version-check',
        '--suppress-analytics',
        '--debug',
        '--device-id',
        '--debug-url',
        '--app-id',
        '--target',
        '--dart-define',
      });
    });

    // A flavored iOS project cannot run `flutter logs`, so the caller hands
    // attach the Dart VM service URL taken from Patrol's own log stream.
    test(
      'attachForHotRestart uses a provided debug URL instead of flutter logs',
      () async {
        const url = 'http://127.0.0.1:54296/4crAtS2Ux7w=/';
        final process = MockProcess();
        when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
        when(() => process.stdout).thenAnswer(
          (_) => Stream<List<int>>.fromIterable([
            utf8.encode('Flutter run key commands.\n'),
          ]),
        );
        when(
          () => process.stderr,
        ).thenAnswer((_) => Stream<List<int>>.fromIterable([]));
        // Awaiting attach to completion disposes its scope, which kills the
        // process.
        when(process.kill).thenReturn(true);
        when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
        when(
          () => processManager.start(any()),
        ).thenAnswer((_) async => process);

        // Keep the test independent of the host: attachForHotRestart consults
        // the real stdin for a terminal to switch into raw mode.
        final stdin = MockStdin();
        when(() => stdin.hasTerminal).thenReturn(false);

        await IOOverrides.runZoned(
          () => flutterTool.attachForHotRestart(
            flutterCommand: flutterCommand,
            deviceId: 'testDeviceId',
            target: 'target',
            appId: 'appId',
            dartDefines: {},
            openDevtools: false,
            attachUsingUrl: true,
            debugUrl: Future.value(url),
            forwardFlutterLogs: false,
          ),
          stdin: () => stdin,
        );

        final commands = verify(
          () => processManager.start(captureAny()),
        ).captured.cast<List<Object>>();

        expect(commands, hasLength(1));

        final args = commands.single.map((arg) => arg.toString()).toList();
        expect(args, containsAllInOrder(['attach', '--debug-url', url]));
        expect(args, isNot(contains('logs')));
      },
    );

    test(
      'hotRestartReady completes once attach announces its key commands',
      () async {
        _stubAttach(processManager, stdoutLines: ['Flutter run key commands.']);

        await flutterTool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'testDeviceId',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
        );

        await expectLater(flutterTool.hotRestartReady, completes);
      },
    );

    test(
      'hotRestartReady stays pending while attach is still starting up',
      () async {
        _stubAttach(
          processManager,
          stdoutLines: ['Syncing files to device...'],
        );

        unawaited(
          flutterTool.attach(
            flutterCommand: flutterCommand,
            deviceId: 'testDeviceId',
            target: 'target',
            appId: 'appId',
            dartDefines: {},
            openBrowser: false,
          ),
        );

        // A hot restart requested in this window is only queued, so callers
        // must not read a pending future as readiness.
        await expectLater(
          flutterTool.hotRestartReady.timeout(
            const Duration(milliseconds: 200),
          ),
          throwsA(isA<TimeoutException>()),
        );
      },
    );

    test('attach returns and reports why when the process exits', () async {
      stubProcess(
        stderr: ['Could not find an option named "--flavor".'],
        exitCode: Future.value(64),
      );

      await flutterTool.attach(
        flutterCommand: flutterCommand,
        deviceId: 'testDeviceId',
        target: 'target',
        appId: 'appId',
        dartDefines: {},
        openBrowser: false,
      );

      final reported = verify(
        () => logger.err(captureAny()),
      ).captured.map((message) => message.toString()).toList();
      expect(
        reported,
        contains(
          'Hot Restart is not available: `flutter attach` exited with code 64',
        ),
      );
      expect(
        reported.join('\n'),
        _containsOnce('Could not find an option named "--flavor".'),
      );
    });

    test('attachFailure carries why attach exited before attaching', () async {
      stubProcess(
        stderr: ['Could not find an option named "--flavor".'],
        exitCode: Future.value(64),
      );

      await flutterTool.attach(
        flutterCommand: flutterCommand,
        deviceId: 'testDeviceId',
        target: 'target',
        appId: 'appId',
        dartDefines: {},
        openBrowser: false,
      );

      final reason = flutterTool.attachFailure;
      expect(reason, contains('exited with code 64'));
      expect(reason, contains('Could not find an option named "--flavor".'));
    });

    test(
      'an exit after attaching records why and refuses a hot restart',
      () async {
        final exited = Completer<int>();
        stubProcess(
          stdout: ['Flutter run key commands.'],
          exitCode: exited.future,
        );

        await flutterTool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'testDeviceId',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
        );
        exited.complete(1);

        final reason = await flutterTool.attachFailed.timeout(
          const Duration(seconds: 1),
        );
        expect(reason, contains('exited with code 1'));
        expect(flutterTool.attachFailure, reason);

        var restarted = false;
        String? failure;
        flutterTool.hotRestart(
          onCompleted: () => restarted = true,
          onFailed: (output) => failure = output,
        );

        verify(() => logger.warn(reason)).called(1);
        expect(restarted, isFalse);
        expect(failure, reason);
      },
    );

    test('an exit fails the restart that waits for attach', () async {
      final exited = Completer<int>();
      stubProcess(
        stdout: ['Syncing files to device...'],
        exitCode: exited.future,
      );
      String? failure;
      flutterTool.hotRestart(onFailed: (output) => failure = output);

      unawaited(
        flutterTool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'testDeviceId',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
        ),
      );
      exited.complete(1);
      await flutterTool.attachFailed.timeout(const Duration(seconds: 1));

      expect(failure, allOf(isNotNull, contains('exited with code 1')));
    });

    test('disposing with the test tree open shows the cursor again', () async {
      final keys = StreamController<List<int>>();
      final scope = DisposeScope();
      final toolLogger = MockLogger();
      final written = <String>[];
      when(() => toolLogger.write(any<String>())).thenAnswer((invocation) {
        written.add(invocation.positionalArguments.first as String);
      });
      final tool =
          FlutterTool(
              logger: toolLogger,
              parentDisposeScope: scope,
              processManager: processManager,
              platform: platform,
              stdin: keys.stream,
              onExit: () async {},
              interactiveTerminal: true,
            )
            ..testSwitcher = TestSwitcher(
              listTests: () => ['patrol_test/a_test.dart'],
              switchTo: (_) async => null,
            );
      final process = stubProcess(stdout: ['Flutter run key commands.']);
      when(process.kill).thenReturn(true);
      await tool.attach(
        flutterCommand: flutterCommand,
        deviceId: 'testDeviceId',
        target: 'target',
        appId: 'appId',
        dartDefines: {},
        openBrowser: false,
      );
      keys.add('t'.codeUnits);
      await pumpEventQueue();
      expect(written.last, contains('\x1b[?25l'));

      await scope.dispose();

      expect(written.last, contains('\x1b[?25h'));
      await keys.close();
    });

    test('a quit fails the hot restart it interrupts', () async {
      final exited = Completer<int>();
      final process = stubProcess(
        stdout: ['Flutter run key commands.'],
        exitCode: exited.future,
      );
      final processStdin = _MockIOSink();
      when(() => process.stdin).thenReturn(processStdin);
      when(() => processStdin.add(any())).thenReturn(null);
      await flutterTool.attach(
        flutterCommand: flutterCommand,
        deviceId: 'testDeviceId',
        target: 'target',
        appId: 'appId',
        dartDefines: {},
        openBrowser: false,
      );
      String? failure;
      flutterTool.hotRestart(onFailed: (output) => failure = output);

      stdin.add('q'.codeUnits);
      await pumpEventQueue();
      exited.complete(0);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(failure, contains('quit before the hot restart finished'));
      expect(flutterTool.attachFailure, isNull);
    });

    test(
      'reattach after flutter attach exited fails without a new attach',
      () async {
        final exited = Completer<int>();
        stubProcess(
          stdout: ['Flutter run key commands.'],
          exitCode: exited.future,
        );
        await flutterTool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'testDeviceId',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
        );
        exited.complete(1);
        final reason = await flutterTool.attachFailed.timeout(
          const Duration(seconds: 1),
        );

        String? failure;
        await flutterTool.reattach(
          dartDefines: {'API_URL': 'two'},
          onFailed: (output) => failure = output,
        );

        expect(failure, reason);
        verify(
          () => processManager.start(
            any(),
            workingDirectory: any(named: 'workingDirectory'),
          ),
        ).called(1);
      },
    );

    test('an exit after q records no failure', () async {
      final exited = Completer<int>();
      stubProcess(
        stdout: ['Flutter run key commands.'],
        exitCode: exited.future,
      );

      await flutterTool.attach(
        flutterCommand: flutterCommand,
        deviceId: 'testDeviceId',
        target: 'target',
        appId: 'appId',
        dartDefines: {},
        openBrowser: false,
      );
      stdin.add('q'.codeUnits);
      await pumpEventQueue();
      exited.complete(0);

      var failed = false;
      unawaited(flutterTool.attachFailed.then((_) => failed = true));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(failed, isFalse);
      expect(flutterTool.attachFailure, isNull);
    });

    test('an exit while the session is disposed records no failure', () async {
      final exited = Completer<int>();
      final process = stubProcess(
        stdout: ['Flutter run key commands.'],
        exitCode: exited.future,
      );
      when(process.kill).thenAnswer((_) {
        if (!exited.isCompleted) {
          exited.complete(-15);
        }
        return true;
      });

      await flutterTool.attach(
        flutterCommand: flutterCommand,
        deviceId: 'testDeviceId',
        target: 'target',
        appId: 'appId',
        dartDefines: {},
        openBrowser: false,
      );
      await disposeScope.dispose();

      var failed = false;
      unawaited(flutterTool.attachFailed.then((_) => failed = true));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(failed, isFalse);
      expect(flutterTool.attachFailure, isNull);
    });

    test('attachFailed carries why attach exited before attaching', () async {
      stubProcess(
        stderr: ['Could not find an option named "--flavor".'],
        exitCode: Future.value(64),
      );

      await flutterTool.attach(
        flutterCommand: flutterCommand,
        deviceId: 'testDeviceId',
        target: 'target',
        appId: 'appId',
        dartDefines: {},
        openBrowser: false,
      );

      final reason = await flutterTool.attachFailed.timeout(
        const Duration(seconds: 1),
      );
      expect(reason, contains('exited with code 64'));
      expect(reason, contains('Could not find an option named "--flavor".'));
    });

    test('logs returns and reports why when the process exits', () async {
      stubProcess(
        stderr: ['You must specify a --flavor option to select one.'],
        exitCode: Future.value(1),
      );

      await flutterTool.logs('testDeviceId', flutterCommand: flutterCommand);

      final reported = verify(
        () => logger.err(captureAny()),
      ).captured.map((message) => message.toString()).toList();
      expect(
        reported,
        contains('Logs are not available: `flutter logs` exited with code 1'),
      );
      expect(
        reported.join('\n'),
        _containsOnce('You must specify a --flavor option'),
      );
    });

    test('r reports why the attach died', () async {
      stubProcess(
        stderr: ['Could not find an option named "--flavor".'],
        exitCode: Future.value(64),
      );

      await flutterTool.attach(
        flutterCommand: flutterCommand,
        deviceId: 'testDeviceId',
        target: 'target',
        appId: 'appId',
        dartDefines: {},
        openBrowser: false,
      );
      stdin.add('r'.codeUnits);
      await Future<void>.delayed(Duration.zero);

      final warned = verify(
        () => logger.warn(captureAny()),
      ).captured.map((message) => message.toString()).join('\n');
      expect(warned, contains('Hot Restart is not available'));
      expect(warned, contains('exited with code 64'));
      expect(warned, isNot(contains('not attached to the app yet')));
      expect(warned, contains('Could not find an option'));
    });

    test('logs survives stdout arriving after the process exits', () async {
      stubProcess(stdout: ['Showing logs:'], exitCode: Future.value(1));

      await flutterTool.logs('testDeviceId', flutterCommand: flutterCommand);
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });

    test('logs does not leave the observation URL pending on exit', () async {
      stubProcess(
        stderr: ['You must specify a --flavor option to select one.'],
        exitCode: Future.value(1),
      );
      final observationUrl = Completer<String?>();

      await flutterTool.logs(
        'testDeviceId',
        flutterCommand: flutterCommand,
        observationUrlCompleter: observationUrl,
      );

      await expectLater(
        observationUrl.future,
        throwsA(
          isA<ToolExit>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('exited with code 1'),
              isNot(contains('You must specify a --flavor option')),
            ),
          ),
        ),
      );
    });

    test(
      'attachForHotRestart stops without an error when disposed while waiting '
      'for the VM service URL',
      () async {
        final exited = Completer<int>();
        final process = stubProcess(exitCode: exited.future);
        when(process.kill).thenAnswer((_) {
          if (!exited.isCompleted) {
            exited.complete(-15);
          }
          return true;
        });
        final stdin = MockStdin();
        when(() => stdin.hasTerminal).thenReturn(false);

        final attached = IOOverrides.runZoned(
          () => flutterTool.attachForHotRestart(
            flutterCommand: flutterCommand,
            deviceId: 'testDeviceId',
            target: 'target',
            appId: 'appId',
            dartDefines: {},
            openDevtools: false,
            attachUsingUrl: true,
            forwardFlutterLogs: false,
          ),
          stdin: () => stdin,
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        await disposeScope.dispose();
        await attached.timeout(const Duration(seconds: 1));
        await exited.future;
        await Future<void>.delayed(const Duration(milliseconds: 100));

        verifyNever(() => logger.err(any()));
        verifyNever(() => processManager.start(any()));
      },
    );

    group('with both a debug URL and flutter logs', () {
      const url = 'http://127.0.0.1:54296/4crAtS2Ux7w=/';

      MockProcess fakeProcess({
        List<String> stdout = const [],
        Future<int>? exitCode,
      }) {
        final process = MockProcess();
        // No real process has this PID, so killing its tree reaches nothing.
        when(() => process.pid).thenReturn(999999999);
        when(() => process.stdout).thenAnswer(
          (_) => Stream<List<int>>.fromIterable([
            for (final line in stdout) utf8.encode('$line\n'),
          ]),
        );
        when(
          () => process.stderr,
        ).thenAnswer((_) => const Stream<List<int>>.empty());
        when(
          () => process.exitCode,
        ).thenAnswer((_) => exitCode ?? Completer<int>().future);
        when(process.kill).thenReturn(true);
        return process;
      }

      void stubAttachAndLogs({
        required MockProcess attach,
        required MockProcess logs,
      }) {
        Future<MockProcess> pick(Invocation invocation) async {
          final args = invocation.positionalArguments.first as List<Object>;
          return args.contains('logs') ? logs : attach;
        }

        when(
          () => processManager.start(
            any(),
            workingDirectory: any(named: 'workingDirectory'),
          ),
        ).thenAnswer(pick);
        when(
          () => processManager.start(
            any(),
            runInShell: any(named: 'runInShell'),
            workingDirectory: any(named: 'workingDirectory'),
          ),
        ).thenAnswer(pick);
      }

      Future<void> attachForHotRestart(Future<String> debugUrl) {
        final terminal = MockStdin();
        when(() => terminal.hasTerminal).thenReturn(false);
        return IOOverrides.runZoned(
          () => flutterTool.attachForHotRestart(
            flutterCommand: flutterCommand,
            deviceId: 'testDeviceId',
            target: 'target',
            appId: 'appId',
            dartDefines: {},
            openDevtools: false,
            attachUsingUrl: true,
            debugUrl: debugUrl,
          ),
          stdin: () => terminal,
        );
      }

      List<String> attachArgs() => verify(
        () => processManager.start(
          captureAny(),
          workingDirectory: any(named: 'workingDirectory'),
        ),
      ).captured.cast<List<Object>>().single.map((arg) => '$arg').toList();

      test(
        'attaches with the debug URL that flutter logs never reported',
        () async {
          stubAttachAndLogs(
            attach: fakeProcess(stdout: ['Flutter run key commands.']),
            logs: fakeProcess(stdout: ['Showing iPhone 17 logs:']),
          );

          await attachForHotRestart(
            Future.value(url),
          ).timeout(const Duration(seconds: 2));

          expect(attachArgs(), containsAllInOrder(['--debug-url', url]));
          verify(() => logger.success('Hot Restart: logs connected')).called(1);
        },
      );

      test(
        'waits for the debug URL when flutter logs exits before reporting one',
        () async {
          final debugUrl = Completer<String>();
          stubAttachAndLogs(
            attach: fakeProcess(stdout: ['Flutter run key commands.']),
            logs: fakeProcess(exitCode: Future.value(1)),
          );

          final attached = attachForHotRestart(debugUrl.future);
          await Future<void>.delayed(const Duration(milliseconds: 100));
          debugUrl.complete(url);
          await attached.timeout(const Duration(seconds: 2));

          expect(attachArgs(), containsAllInOrder(['--debug-url', url]));
        },
      );
    });

    test(
      'q quits a session that is still waiting for the VM service URL',
      () async {
        var exits = 0;
        final tool = FlutterTool(
          logger: logger,
          parentDisposeScope: disposeScope,
          processManager: processManager,
          platform: platform,
          stdin: stdin.stream,
          onExit: () async => exits++,
        );
        final terminal = MockStdin();
        when(() => terminal.hasTerminal).thenReturn(false);
        final debugUrl = Completer<String>();

        final attached = IOOverrides.runZoned(
          () => tool.attachForHotRestart(
            flutterCommand: flutterCommand,
            deviceId: 'testDeviceId',
            target: 'target',
            appId: 'appId',
            dartDefines: {},
            openDevtools: false,
            attachUsingUrl: true,
            debugUrl: debugUrl.future,
            forwardFlutterLogs: false,
          ),
          stdin: () => terminal,
        );
        await Future<void>.delayed(Duration.zero);
        stdin.add('q'.codeUnits);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(exits, 1);
        // The quit stops the app, so the URL never comes.
        debugUrl.completeError(const ToolExit('The app exited'));
        await attached.timeout(const Duration(seconds: 1));
        verifyNever(() => processManager.start(any()));
      },
    );
  });

  group('getObservationUrl', () {
    test('extracts URL from line with preceding text', () {
      const line =
          'The Dart VM service is listening on http://127.0.0.1:52263/F2-CH29gR1k=/';
      expect(getObservationUrl(line), 'http://127.0.0.1:52263/F2-CH29gR1k=/');
    });

    test('returns line unchanged when it starts with URL', () {
      const line = 'http://127.0.0.1:9104?uri=http://127.0.0.1:52263/';
      expect(getObservationUrl(line), line);
    });

    test('throws FormatException when line contains no URL', () {
      const line = 'no url here';
      expect(() => getObservationUrl(line), throwsFormatException);
    });
  });

  group('getDevtoolsUrl', () {
    test('old Flutter format - no path before query', () {
      const line =
          'The Flutter DevTools debugger and profiler is available at: '
          'http://127.0.0.1:9104?uri=http://127.0.0.1:52263/F2-CH29gR1k=/';
      expect(
        getDevtoolsUrl(line),
        'http://127.0.0.1:9104/patrol_ext?uri=http://127.0.0.1:52263/F2-CH29gR1k=/',
      );
    });

    test('old Flutter format - slash before query', () {
      const line =
          'The Flutter DevTools debugger and profiler is available at: '
          'http://127.0.0.1:9104/?uri=http://127.0.0.1:52263/F2-CH29gR1k=/';
      expect(
        getDevtoolsUrl(line),
        'http://127.0.0.1:9104/patrol_ext?uri=http://127.0.0.1:52263/F2-CH29gR1k=/',
      );
    });

    test('new Flutter format - DevTools embedded in DDS with ws:// uri', () {
      const line =
          'The Flutter DevTools debugger and profiler is available at: '
          'http://127.0.0.1:57458/q2xYo4wYWtA=/devtools/?uri=ws://127.0.0.1:57458/q2xYo4wYWtA=/ws';
      expect(
        getDevtoolsUrl(line),
        'http://127.0.0.1:57458/q2xYo4wYWtA=/devtools/patrol_ext?uri=ws://127.0.0.1:57458/q2xYo4wYWtA=/ws',
      );
    });

    test(
      'new Flutter format - DevTools embedded in DDS without trailing slash',
      () {
        const line =
            'The Flutter DevTools debugger and profiler is available at: '
            'http://127.0.0.1:57458/q2xYo4wYWtA=/devtools?uri=ws://127.0.0.1:57458/q2xYo4wYWtA=/ws';
        expect(
          getDevtoolsUrl(line),
          'http://127.0.0.1:57458/q2xYo4wYWtA=/devtools/patrol_ext?uri=ws://127.0.0.1:57458/q2xYo4wYWtA=/ws',
        );
      },
    );

    test('produces no double slashes', () {
      const line =
          'http://127.0.0.1:57458/q2xYo4wYWtA=/devtools/?uri=ws://127.0.0.1:57458/q2xYo4wYWtA=/ws';
      final result = getDevtoolsUrl(line);
      final pathPart = Uri.parse(result).path;
      expect(pathPart, isNot(contains('//')));
    });
  });

  group('adb forwards left by attach', () {
    late StreamController<List<int>> attachStdout;

    /// A finished adb run that printed [stdout], or one that never finishes.
    MockProcess adbRun({String stdout = '', bool hangs = false}) {
      final process = MockProcess();
      when(process.kill).thenReturn(true);
      when(
        () => process.stdout,
      ).thenAnswer((_) => Stream.value(utf8.encode(stdout)));
      when(
        () => process.stderr,
      ).thenAnswer((_) => const Stream<List<int>>.empty());
      when(
        () => process.exitCode,
      ).thenAnswer((_) => hangs ? Completer<int>().future : Future.value(0));
      return process;
    }

    /// A `flutter attach` that stays up until the scope is disposed and
    /// connects when the test writes its key commands to [attachStdout].
    void stubAttachProcess() {
      attachStdout = StreamController<List<int>>();
      final process = MockProcess();
      // No real process has this PID, so killing its tree reaches nothing else.
      when(() => process.pid).thenReturn(999999999);
      when(process.kill).thenReturn(true);
      when(() => process.stdout).thenAnswer((_) => attachStdout.stream);
      when(
        () => process.stderr,
      ).thenAnswer((_) => const Stream<List<int>>.empty());
      when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
      when(
        () => processManager.start(any(that: contains('attach'))),
      ).thenAnswer((_) async => process);
    }

    void stubForwardRemoval() {
      when(
        () => processManager.start(any(that: contains('--remove'))),
      ).thenAnswer((_) async => adbRun());
    }

    Future<void> attachAndConnect({required bool removeAdbForwards}) async {
      unawaited(
        flutterTool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'emulator-5554',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
          removeAdbForwards: removeAdbForwards,
        ),
      );
      await untilCalled(
        () => processManager.start(any(that: contains('attach'))),
      );
      attachStdout.add(utf8.encode('Flutter run key commands.\n'));
      await pumpEventQueue();
    }

    test('removes the ones attach added before it connected', () async {
      stubAttachProcess();
      stubForwardRemoval();
      const attachAdded =
          'emulator-5554 tcp:8081 tcp:8081\n'
          'emulator-5554 tcp:62910 tcp:33925\n'
          'emulator-5554 tcp:9000 tcp:9000\n'
          'emulator-5554 tcp:9222 localabstract:chrome_devtools_remote\n'
          'other-device tcp:1 tcp:2\n';
      final listings = ['emulator-5554 tcp:8081 tcp:8081\n', attachAdded];
      when(
        () => processManager.start(['adb', 'forward', '--list']),
      ).thenAnswer((_) async => adbRun(stdout: listings.removeAt(0)));

      await attachAndConnect(removeAdbForwards: true);
      await disposeScope.dispose();

      verify(
        () => processManager.start([
          'adb',
          '-s',
          'emulator-5554',
          'forward',
          '--remove',
          'tcp:62910',
        ]),
      ).called(1);
      verifyNever(() => processManager.start(any(that: contains('tcp:9000'))));
      verifyNever(() => processManager.start(any(that: contains('tcp:9222'))));
      verifyNever(() => processManager.start(any(that: contains('tcp:1'))));
      // Quitting removes the recorded set without listing again.
      expect(listings, isEmpty);
    });

    test('leaves forwards alone when not asked to', () async {
      stubAttachProcess();

      await attachAndConnect(removeAdbForwards: false);
      await disposeScope.dispose();

      verifyNever(() => processManager.start(any(that: contains('adb'))));
    });

    test('is a no-op when adb is not there', () async {
      stubAttachProcess();
      when(
        () => processManager.start(['adb', 'forward', '--list']),
      ).thenThrow(const ProcessException('adb', ['forward', '--list']));

      await attachAndConnect(removeAdbForwards: true);
      await disposeScope.dispose();

      verifyNever(() => processManager.start(any(that: contains('--remove'))));
    });

    test('kills an adb that hangs and attaches anyway', () async {
      final tool = FlutterTool(
        logger: MockLogger(),
        parentDisposeScope: disposeScope,
        processManager: processManager,
        platform: platform,
        stdin: const Stream<List<int>>.empty(),
        onExit: () async {},
        adbTimeout: const Duration(milliseconds: 10),
      );
      stubAttachProcess();
      final hung = adbRun(hangs: true);
      when(
        () => processManager.start(['adb', 'forward', '--list']),
      ).thenAnswer((_) async => hung);

      unawaited(
        tool.attach(
          flutterCommand: flutterCommand,
          deviceId: 'emulator-5554',
          target: 'target',
          appId: 'appId',
          dartDefines: {},
          openBrowser: false,
          removeAdbForwards: true,
        ),
      );
      await untilCalled(
        () => processManager.start(any(that: contains('attach'))),
      );

      verify(hung.kill).called(1);
    });
  });
}

/// Answers `start` whatever working directory it is given.
void _stubStart(MockProcessManager processManager, MockProcess process) {
  when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);
  when(
    () => processManager.start(
      any(),
      workingDirectory: any(named: 'workingDirectory'),
    ),
  ).thenAnswer((_) async => process);
  when(
    () => processManager.start(
      any(),
      runInShell: any(named: 'runInShell'),
      workingDirectory: any(named: 'workingDirectory'),
    ),
  ).thenAnswer((_) async => process);
}

/// Stubs a spawned process whose stdout replays [stdoutLines].
void _stubAttach(
  MockProcessManager processManager, {
  required List<String> stdoutLines,
}) {
  final process = MockProcess();
  when(() => process.stdout).thenAnswer(
    (_) => Stream<List<int>>.fromIterable([
      for (final line in stdoutLines) utf8.encode('$line\n'),
    ]),
  );
  when(() => process.stderr).thenAnswer((_) => const Stream<List<int>>.empty());
  _stubStart(processManager, process);
}

Matcher _containsOnce(String substring) => predicate<String>(
  (text) => substring.allMatches(text).length == 1,
  'contains "$substring" exactly once',
);
