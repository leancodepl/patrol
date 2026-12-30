import 'dart:async';
import 'dart:io' show IOOverrides, Stdout;

import 'package:mason_logger/mason_logger.dart' show overrideAnsiOutput;
import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/base/logger.dart' show Logger;
import 'package:patrol_cli/src/crossplatform/restart_failure.dart';
import 'package:patrol_cli/src/crossplatform/test_file_chooser.dart';
import 'package:test/test.dart';

import '../src/mocks.dart';

const _testFiles = [
  'patrol_test/example_test.dart',
  'patrol_test/internal/group_test.dart',
  'patrol_test/internal/deep/x_test.dart',
  'patrol_test/web/web_test.dart',
];

final _ansi = RegExp('\x1b\\[[0-9;]*m');

List<String> _plain(List<String> lines) => [
  for (final line in lines) line.replaceAll(_ansi, ''),
];

List<String> _rows(TestTree tree, {int height = 20}) {
  final lines = _plain(tree.render(height: height));
  return lines.sublist(1, lines.length - 1);
}

void main() {
  group('TestTree', () {
    test('shows the common directory with its subdirectories folded', () {
      final tree = TestTree(_testFiles);

      expect(_plain(tree.render(height: 20)).first, 'patrol_test/');
      expect(_rows(tree), [
        '❯ ▸ internal/',
        '  ▸ web/',
        '    example_test.dart',
      ]);
    });

    test('unfolds the directory of the running test and points at it', () {
      final tree = TestTree(
        _testFiles,
        current: 'patrol_test/internal/group_test.dart',
      );

      expect(_rows(tree), [
        '  ▾ internal/',
        '    ▸ deep/',
        '❯     group_test.dart (running)',
        '  ▸ web/',
        '    example_test.dart',
      ]);
    });

    test(
      'unfolds with right, steps in with a second right, picks with Enter',
      () {
        final tree = TestTree(_testFiles);

        expect(tree.onKey(TreeKey.right), TreeOutcome.redraw);
        expect(tree.onKey(TreeKey.right), TreeOutcome.redraw);
        expect(tree.onKey(TreeKey.down), TreeOutcome.redraw);
        expect(tree.onKey(TreeKey.enter), TreeOutcome.chosen);
        expect(tree.chosen, 'patrol_test/internal/group_test.dart');
      },
    );

    test('left goes to the parent directory, then folds it', () {
      final tree = TestTree(
        _testFiles,
        current: 'patrol_test/internal/group_test.dart',
      )..onKey(TreeKey.left);

      expect(_rows(tree).first, '❯ ▾ internal/');
      tree.onKey(TreeKey.left);
      expect(_rows(tree), [
        '❯ ▸ internal/',
        '  ▸ web/',
        '    example_test.dart',
      ]);
    });

    test('Enter on a directory folds and unfolds it', () {
      final tree = TestTree(_testFiles)
        ..onKey(TreeKey.down)
        ..onKey(TreeKey.enter);

      expect(_rows(tree)[1], '❯ ▾ web/');
      tree.onKey(TreeKey.enter);
      expect(_rows(tree)[1], '❯ ▸ web/');
    });

    test('keeps the cursor inside the rows', () {
      final tree = TestTree(_testFiles)..onKey(TreeKey.up);
      expect(_rows(tree).first, startsWith('❯'));

      for (var i = 0; i < 5; i++) {
        tree.onKey(TreeKey.down);
      }
      expect(_rows(tree).last, '❯   example_test.dart');
    });

    test('scrolls to keep the cursor in view within the height', () {
      final files = [
        for (var i = 0; i < 10; i++) 'patrol_test/t${i}_test.dart',
      ];
      final tree = TestTree(files, current: 'patrol_test/t8_test.dart');

      expect(_rows(tree, height: 7), [
        '  ↑ 6 more',
        '    t6_test.dart',
        '    t7_test.dart',
        '❯   t8_test.dart (running)',
        '  ↓ 1 more',
      ]);
    });

    test('folds the backslash paths of a Windows host', () {
      final tree = TestTree([
        r'patrol_test\example_test.dart',
        r'patrol_test\internal\group_test.dart',
      ]);

      expect(_plain(tree.render(height: 20)).first, 'patrol_test/');
      expect(_rows(tree), ['❯ ▸ internal/', '    example_test.dart']);
      tree
        ..onKey(TreeKey.right)
        ..onKey(TreeKey.right);
      expect(tree.onKey(TreeKey.enter), TreeOutcome.chosen);
      expect(tree.chosen, r'patrol_test\internal\group_test.dart');
    });

    test('never draws more lines than the height', () {
      final files = [
        for (var i = 0; i < 30; i++) 'patrol_test/t${i}_test.dart',
      ];
      final tree = TestTree(files, current: 'patrol_test/t15_test.dart');

      for (final height in [9, 10, 24]) {
        final lines = _plain(tree.render(height: height));
        expect(lines, hasLength(height));
        expect(lines[1], startsWith('  ↑'));
        expect(lines[lines.length - 2], startsWith('  ↓'));
      }
      expect(TestTree(_testFiles).render(height: 24), hasLength(5));
    });

    test('keeps the cursor row in a terminal of any height', () {
      final manyFiles = [
        for (var i = 0; i < 30; i++) 'patrol_test/t${i}_test.dart',
      ];
      final trees = [
        for (final current in ['t0', 't15', 't29'])
          () =>
              TestTree(manyFiles, current: 'patrol_test/${current}_test.dart'),
        () => TestTree(_testFiles),
      ];

      for (final tree in trees) {
        for (var height = 1; height <= 8; height++) {
          final lines = _plain(tree().render(height: height));
          expect(lines.length, lessThanOrEqualTo(height), reason: '$height');
          expect(
            lines.where((line) => line.startsWith('❯')),
            hasLength(1),
            reason: '$height',
          );
        }
      }
    });

    test('cuts lines to the width and resets their style', () {
      overrideAnsiOutput(true, () {
        final longTest = 'patrol_test/${'very_' * 10}long_test.dart';
        final tree = TestTree([
          longTest,
          'patrol_test/short_test.dart',
        ], current: longTest);
        final lines = tree.render(height: 20, width: 24);

        expect(_plain(lines), [
          'patrol_test/',
          '    short_test.dart',
          '❯   very_very_very_very…',
          '↑↓ move  ←→ fold  Enter…',
        ]);
        expect(lines[2], endsWith('…\x1b[0m'));
      });
    });

    test('cancels with Esc', () {
      expect(TestTree(_testFiles).onKey(TreeKey.cancel), TreeOutcome.cancelled);
    });

    test('numbers the files in the order it lists them', () {
      final tree = TestTree(_testFiles);

      expect(tree.files, [
        'patrol_test/internal/deep/x_test.dart',
        'patrol_test/internal/group_test.dart',
        'patrol_test/web/web_test.dart',
        'patrol_test/example_test.dart',
      ]);
      expect(tree.numberedLines(), [
        'patrol_test/',
        'internal/',
        '  deep/',
        '    1 x_test.dart',
        '  2 group_test.dart',
        'web/',
        '  3 web_test.dart',
        '4 example_test.dart',
      ]);
    });
  });

  group('TestTree with multiSelect', () {
    test('titles the tree for a run and marks no file at first', () {
      final tree = TestTree(_testFiles, multiSelect: true);
      final lines = _plain(tree.render(height: 20));

      expect(lines.first, 'Choose test files to run from patrol_test/');
      expect(_rows(tree), [
        '❯ ▸ ○ internal/',
        '  ▸ ○ web/',
        '    ○ example_test.dart',
      ]);
      expect(
        lines.last,
        '↑↓ move  ←→ fold  Space mark  Enter run  Esc cancel  ·  0 marked',
      );
    });

    test('Space marks the file under the cursor, and unmarks it again', () {
      final tree = TestTree(_testFiles, multiSelect: true)
        ..onKey(TreeKey.down)
        ..onKey(TreeKey.down);

      expect(tree.onKey(TreeKey.mark), TreeOutcome.redraw);
      expect(_rows(tree).last, '❯   ◉ example_test.dart');
      expect(_plain(tree.render(height: 20)).last, endsWith('·  1 marked'));
      expect(tree.marked, ['patrol_test/example_test.dart']);

      tree.onKey(TreeKey.mark);
      expect(_rows(tree).last, '❯   ○ example_test.dart');
      expect(tree.marked, isEmpty);
    });

    test('Space on a directory marks every test file under it', () {
      final tree = TestTree(_testFiles, multiSelect: true)..onKey(TreeKey.mark);

      expect(tree.marked, [
        'patrol_test/internal/deep/x_test.dart',
        'patrol_test/internal/group_test.dart',
      ]);
      tree.onKey(TreeKey.right);
      expect(_rows(tree).take(3), [
        '❯ ▾ ◉ internal/',
        '    ▸ ◉ deep/',
        '      ◉ group_test.dart',
      ]);
    });

    test('shows a directory with some of its files marked', () {
      final tree = TestTree(_testFiles, multiSelect: true)
        ..onKey(TreeKey.right)
        ..onKey(TreeKey.down)
        ..onKey(TreeKey.down)
        ..onKey(TreeKey.mark);

      expect(_rows(tree).take(3), [
        '  ▾ ◐ internal/',
        '    ▸ ○ deep/',
        '❯     ◉ group_test.dart',
      ]);
    });

    test('Space on a partly marked directory marks the rest of it', () {
      final tree = TestTree(_testFiles, multiSelect: true)
        ..onKey(TreeKey.right)
        ..onKey(TreeKey.down)
        ..onKey(TreeKey.down)
        ..onKey(TreeKey.mark)
        ..onKey(TreeKey.left)
        ..onKey(TreeKey.mark);

      expect(tree.marked, hasLength(2));

      tree.onKey(TreeKey.mark);
      expect(tree.marked, isEmpty);
    });

    test('Enter runs the marked files wherever the cursor is', () {
      final tree = TestTree(_testFiles, multiSelect: true)
        ..onKey(TreeKey.down)
        ..onKey(TreeKey.down)
        ..onKey(TreeKey.mark)
        ..onKey(TreeKey.up)
        ..onKey(TreeKey.mark)
        ..onKey(TreeKey.up);

      expect(tree.onKey(TreeKey.enter), TreeOutcome.chosen);
      expect(tree.chosenFiles, [
        'patrol_test/web/web_test.dart',
        'patrol_test/example_test.dart',
      ]);
    });

    test('Enter with nothing marked runs the file under the cursor', () {
      final tree = TestTree(_testFiles, multiSelect: true)
        ..onKey(TreeKey.up)
        ..onKey(TreeKey.down)
        ..onKey(TreeKey.down)
        ..onKey(TreeKey.down);

      expect(tree.onKey(TreeKey.enter), TreeOutcome.chosen);
      expect(tree.chosenFiles, ['patrol_test/example_test.dart']);
    });

    test('Enter with nothing marked folds and unfolds a directory', () {
      final tree = TestTree(_testFiles, multiSelect: true);

      expect(tree.onKey(TreeKey.enter), TreeOutcome.redraw);
      expect(_rows(tree).first, '❯ ▾ ○ internal/');
      expect(tree.onKey(TreeKey.enter), TreeOutcome.redraw);
      expect(_rows(tree).first, '❯ ▸ ○ internal/');
    });
  });

  group('TestTree without multiSelect', () {
    test('Space picks the file under the cursor like Enter', () {
      final tree = TestTree(
        _testFiles,
        current: 'patrol_test/internal/group_test.dart',
      );

      expect(tree.onKey(TreeKey.mark), TreeOutcome.chosen);
      expect(tree.chosen, 'patrol_test/internal/group_test.dart');
      expect(tree.marked, isEmpty);
    });

    test('Space folds a directory like Enter', () {
      final tree = TestTree(_testFiles)..onKey(TreeKey.mark);

      expect(_rows(tree).first, '❯ ▾ internal/');
    });
  });

  group('TreeKey.parse', () {
    test('reads Space as mark', () {
      expect(TreeKey.parse(' '.codeUnits), [TreeKey.mark]);
    });

    test('reads arrow keys, Enter and a lone Esc', () {
      expect(TreeKey.parse('\x1b[A\x1b[B\x1bOC\x1b[D\r\x1b'.codeUnits), [
        TreeKey.up,
        TreeKey.down,
        TreeKey.right,
        TreeKey.left,
        TreeKey.enter,
        TreeKey.cancel,
      ]);
    });

    test('ignores keys the tree has no use for', () {
      expect(TreeKey.parse('x'.codeUnits), [TreeKey.other]);
    });
  });

  group('TestFileChooser in a terminal', () {
    late List<String> switchedTo;
    late TestFileChooser chooser;
    late TestSwitcher switcher;

    setUp(() {
      switchedTo = [];
      chooser = TestFileChooser(MockLogger(), interactive: true);
      switcher = TestSwitcher(
        listTests: () => _testFiles,
        currentTest: () => 'patrol_test/example_test.dart',
        switchTo: (testFile) async {
          switchedTo.add(testFile);
          return null;
        },
      );
    });

    test('prints log output only once the tree closes', () {
      final printed = StringBuffer();
      final out = _Out(printed);
      final logger = IOOverrides.runZoned(
        Logger.new,
        stdout: () => out,
        stderr: () => out,
      );
      final chooser = TestFileChooser(
        logger,
        interactive: true,
        terminalSize: () => (lines: 24, columns: 80),
      )..offer(switcher);

      logger.info('from the app');
      expect(printed.toString(), isNot(contains('from the app')));

      chooser.dismiss();
      expect(printed.toString(), endsWith('from the app\n'));
    });

    test('dismiss shows the cursor the tree hid', () {
      final logger = MockLogger();
      final written = <String>[];
      when(() => logger.writeThrough(any())).thenAnswer((invocation) {
        written.add(invocation.positionalArguments.first as String);
      });
      TestFileChooser(logger, interactive: true)
        ..offer(switcher)
        ..dismiss();

      expect(written.first, contains('\x1b[?25l'));
      expect(written.last, contains('\x1b[?25h'));
    });

    test('draws every frame within a short terminal', () async {
      final logger = MockLogger();
      final written = <String>[];
      when(() => logger.writeThrough(any())).thenAnswer((invocation) {
        written.add(invocation.positionalArguments.first as String);
      });
      final manyFiles = [
        for (var i = 0; i < 30; i++) 'patrol_test/t${i}_test.dart',
      ];
      final chooser =
          TestFileChooser(
            logger,
            interactive: true,
            terminalSize: () => (lines: 6, columns: 20),
          )..offer(
            TestSwitcher(
              listTests: () => manyFiles,
              switchTo: (_) async => null,
            ),
          );
      for (var i = 0; i < 10; i++) {
        await chooser.onKeys('\x1b[B'.codeUnits);
      }

      expect(written, hasLength(11));
      final start = RegExp('^(?:\x1b\\[\\?25l|\x1b\\[(\\d+)A\r\x1b\\[J)');
      var drawnLines = 0;
      for (final frame in written) {
        final match = start.matchAsPrefix(frame)!;
        expect(int.tryParse(match[1] ?? '') ?? 0, drawnLines);
        final lines = _plain(
          frame.substring(match.end).split('\n')..removeLast(),
        );
        expect(lines.length, lessThanOrEqualTo(5));
        for (final line in lines) {
          expect(line.runes.length, lessThanOrEqualTo(19), reason: line);
        }
        drawnLines = lines.length;
      }
    });

    test('switches to the test file picked with the arrows', () async {
      chooser.offer(switcher);
      await chooser.onKeys('\x1b[A'.codeUnits);
      await chooser.onKeys('\x1b[C'.codeUnits);
      await chooser.onKeys('\x1b[B'.codeUnits);
      await chooser.onKeys('\r'.codeUnits);

      expect(switchedTo, ['patrol_test/web/web_test.dart']);
      expect(chooser.isChoosing, isFalse);
    });

    test('switches to the test file under the cursor on Space', () async {
      chooser.offer(switcher);
      await chooser.onKeys(' '.codeUnits);

      expect(switchedTo, ['patrol_test/example_test.dart']);
      expect(chooser.isChoosing, isFalse);
    });

    test('ignores other keys and stops choosing on Esc', () async {
      chooser.offer(switcher);
      await chooser.onKeys('x'.codeUnits);
      expect(chooser.isChoosing, isTrue);

      await chooser.onKeys([0x1b]);
      expect(chooser.isChoosing, isFalse);
      expect(switchedTo, isEmpty);
    });

    test('drops keys typed after the pick', () async {
      final switched = Completer<RestartFailure?>();
      final slowSwitcher = TestSwitcher(
        listTests: () => _testFiles,
        currentTest: () => 'patrol_test/example_test.dart',
        switchTo: (testFile) => switched.future,
      );
      chooser.offer(slowSwitcher);
      final picking = chooser.onKeys('\rq'.codeUnits);
      expect(chooser.isChoosing, isFalse);
      switched.complete(null);
      await picking;
    });
  });
}

class _Out extends Fake implements Stdout {
  _Out(this.printed);

  final StringBuffer printed;

  @override
  void write(Object? object) => printed.write(object);

  @override
  void writeln([Object? object = '']) => printed.writeln(object);
}
