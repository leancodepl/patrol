import 'dart:async';
import 'dart:io' as io;

import 'package:dispose_scope/dispose_scope.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/base/terminal.dart';
import 'package:patrol_cli/src/crossplatform/test_target_picker.dart';
import 'package:test/test.dart';

import '../src/mocks.dart';

const _testFiles = [
  'patrol_test/example_test.dart',
  'patrol_test/internal/group_test.dart',
  'patrol_test/web/web_test.dart',
];

void main() {
  late StreamController<List<int>> stdin;
  var stdinCancelled = false;
  late MockTerminal terminal;
  late MockLogger logger;
  late List<String> written;
  late DisposeScope disposeScope;
  late TestTargetPicker picker;
  final modes = StdinModes(echoMode: true, lineMode: true);

  setUpAll(() => registerFallbackValue(modes));

  setUp(() {
    stdinCancelled = false;
    stdin = StreamController(onCancel: () => stdinCancelled = true);
    terminal = MockTerminal();
    when(() => terminal.isInteractive).thenReturn(true);
    when(terminal.enableRawMode).thenReturn(modes);
    logger = MockLogger();
    written = [];
    when(() => logger.writeThrough(any<String>())).thenAnswer((invocation) {
      written.add(invocation.positionalArguments.first as String);
    });
    disposeScope = DisposeScope();
    picker = TestTargetPicker(
      stdin: stdin.stream,
      terminal: terminal,
      parentDisposeScope: disposeScope,
      logger: logger,
    );
  });

  void expectTerminalRestored() {
    verify(() => terminal.restoreModes(modes)).called(1);
    expect(written.first, contains('\x1b[?25l'));
    expect(written.last, contains('\x1b[?25h'));
    expect(stdin.isPaused, isTrue);
    expect(stdinCancelled, isFalse);
  }

  test('fails at once without an interactive terminal', () async {
    when(() => terminal.isInteractive).thenReturn(false);

    await expectLater(
      picker.pick(_testFiles),
      throwsA(
        isA<ToolExit>().having(
          (e) => e.message,
          'message',
          allOf(contains('--target'), contains('terminal')),
        ),
      ),
    );
    expect(stdin.hasListener, isFalse);
    verifyNever(terminal.enableRawMode);
  });

  test('fails like without a terminal when raw mode is refused', () async {
    when(
      terminal.enableRawMode,
    ).thenThrow(const io.StdinException('Error setting terminal line mode'));

    await expectLater(
      picker.pick(_testFiles),
      throwsA(
        isA<ToolExit>().having(
          (e) => e.message,
          'message',
          allOf(contains('--target'), contains('terminal')),
        ),
      ),
    );
    expect(stdin.hasListener, isFalse);
    verifyNever(() => logger.write(any<String>()));
    verifyNever(() => terminal.restoreModes(any()));
    await disposeScope.dispose();
  });

  test('returns the marked test files on Enter', () async {
    final picked = picker.pick(_testFiles);
    stdin
      ..add('\x1b[B\x1b[B'.codeUnits)
      ..add(' '.codeUnits)
      ..add('\x1b[A\x1b[A '.codeUnits)
      ..add('\r'.codeUnits);

    expect(await picked, [
      'patrol_test/internal/group_test.dart',
      'patrol_test/example_test.dart',
    ]);
    expectTerminalRestored();
    verify(
      () => logger.info(
        'Test files to run: patrol_test/internal/group_test.dart, '
        'patrol_test/example_test.dart',
      ),
    ).called(1);
  });

  test('fails on Esc', () async {
    final picked = expectLater(
      picker.pick(_testFiles),
      throwsA(
        isA<ToolExit>().having(
          (e) => e.message,
          'message',
          'Test file selection was cancelled',
        ),
      ),
    );
    stdin.add([0x1b]);

    await picked;
    expectTerminalRestored();
  });

  test('is interrupted when the run is disposed on Ctrl+C', () async {
    final picked = expectLater(
      picker.pick(_testFiles),
      throwsA(isA<ToolInterrupted>()),
    );
    await Future<void>.delayed(Duration.zero);
    await disposeScope.dispose();

    await picked;
    expectTerminalRestored();
  });

  test('fails when stdin closes', () async {
    final picked = expectLater(
      picker.pick(_testFiles),
      throwsA(isA<ToolExit>()),
    );
    await stdin.close();

    await picked;
    verify(() => terminal.restoreModes(modes)).called(1);
    expect(written.last, contains('\x1b[?25h'));
  });
}
