import 'dart:io' as io;
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:patrol_cli/src/base/logger.dart';
import 'package:patrol_cli/src/base/terminal.dart';
import 'package:patrol_cli/src/crossplatform/restart_failure.dart';

/// What `t` in a develop session needs to switch the test file it runs.
class TestSwitcher {
  const TestSwitcher({
    required this.listTests,
    required this.switchTo,
    this.currentTest,
  });

  /// The test files to offer, as the user names them.
  final List<String> Function() listTests;

  /// The test file the session runs, named as [listTests] names it.
  final String? Function()? currentTest;

  /// Hot-restarts the session into the test file. Returns null once it runs
  /// it, otherwise why it does not.
  final Future<RestartFailure?> Function(String testFile) switchTo;
}

/// The `t` key of a develop session.
///
/// In an interactive terminal it draws the test files as a tree to walk with
/// the arrow keys. Elsewhere it prints them numbered and switches to the one
/// whose number the user types before Enter; any other key cancels.
class TestFileChooser {
  TestFileChooser(
    this._logger, {
    bool? interactive,
    TerminalSize Function()? terminalSize,
  }) : _interactive = interactive ?? Terminal(_logger).isInteractive,
       _screen = TreeScreen(_logger, terminalSize: terminalSize);

  final Logger _logger;
  final bool _interactive;
  final TreeScreen _screen;

  TestSwitcher? _switcher;
  TestTree? _tree;
  List<String>? _numbered;
  var _typed = '';

  /// Whether keys go to the choice instead of the session.
  bool get isChoosing => _switcher != null;

  void offer(TestSwitcher switcher) {
    final testFiles = switcher.listTests();
    if (testFiles.isEmpty) {
      _logger.warn('No test files to switch to.');
      return;
    }
    _switcher = switcher;
    final tree = TestTree(testFiles, current: switcher.currentTest?.call());
    if (_interactive) {
      _tree = tree;
      _screen.draw(tree);
    } else {
      _numbered = tree.files;
      _typed = '';
      _logger.info(
        [
          'Type the number of the test file to run, then Enter:',
          ...tree.numberedLines(),
        ].join('\n'),
      );
    }
  }

  /// Handles keys typed while choosing, and returns once a chosen switch has
  /// ended.
  Future<void> onKeys(List<int> keys) async {
    if (_tree != null) {
      for (final key in TreeKey.parse(keys)) {
        if (!isChoosing) {
          return;
        }
        await _onTreeKey(key);
      }
      return;
    }
    for (final char in String.fromCharCodes(keys).split('')) {
      if (!isChoosing) {
        return;
      }
      await _onNumberKey(char);
    }
  }

  Future<void> _onTreeKey(TreeKey key) async {
    final tree = _tree!;
    switch (tree.onKey(key)) {
      case TreeOutcome.redraw:
        _screen.draw(tree);
      case TreeOutcome.cancelled:
        _close();
        _logger.info('Test switch cancelled.');
      case TreeOutcome.chosen:
        final switcher = _switcher!;
        _close();
        await _switch(switcher, tree.chosen!);
    }
  }

  Future<void> _onNumberKey(String char) async {
    if (RegExp('[0-9]').hasMatch(char)) {
      _typed += char;
      return;
    }
    final numbered = _numbered!;
    final switcher = _switcher!;
    final index = int.tryParse(_typed);
    _switcher = null;
    _numbered = null;
    _typed = '';
    if ((char != '\r' && char != '\n') || index == null) {
      _logger.info('Test switch cancelled.');
      return;
    }
    if (index < 1 || index > numbered.length) {
      _logger.warn('No test file numbered $index.');
      return;
    }
    await _switch(switcher, numbered[index - 1]);
  }

  Future<void> _switch(TestSwitcher switcher, String testFile) async {
    _logger.success('Hot Restart into $testFile...');
    final failure = await switcher.switchTo(testFile);
    if (failure == null) {
      return;
    }
    if (failure.settled case final settled?) {
      _logger.warn(_firstLine(failure.message));
      final late = await settled;
      if (late == null) {
        _logger.success('Hot Restart into $testFile finished');
      } else {
        _warnPrevious(late);
      }
      return;
    }
    _warnPrevious(failure);
  }

  void _warnPrevious(RestartFailure failure) => _logger.warn(
    'Still running the previous test file: ${_firstLine(failure.message)}',
  );

  static String _firstLine(String text) => text.split('\n').first;

  /// Ends a choice in progress. The tree hides the terminal cursor until it
  /// closes, so a session that ends with it open calls this.
  void dismiss() {
    if (_tree != null) {
      _close();
    }
    _switcher = null;
    _numbered = null;
  }

  void _close() {
    _screen.close();
    _tree = null;
    _switcher = null;
  }
}

/// Draws a [TestTree] in place in the terminal. Until [close] the cursor stays
/// hidden and the logger holds its other output, so nothing scrolls the tree
/// out of the redraw's reach.
class TreeScreen {
  TreeScreen(this._logger, {TerminalSize Function()? terminalSize})
    : _terminalSize = terminalSize ?? _stdoutSize;

  static TerminalSize _stdoutSize() {
    try {
      return (
        lines: io.stdout.terminalLines,
        columns: io.stdout.terminalColumns,
      );
    } on io.StdoutException {
      return (lines: 24, columns: 80);
    }
  }

  final Logger _logger;
  final TerminalSize Function() _terminalSize;
  var _drawnLines = 0;

  /// Draws [tree] over what the previous call drew.
  void draw(TestTree tree) {
    final size = _terminalSize();
    // The redraw reaches only lines still on screen, and the cursor waits on
    // the line below the tree. Some terminals wrap a line that fills the last
    // column.
    final lines = tree.render(height: size.lines - 1, width: size.columns - 1);
    final out = StringBuffer();
    if (_drawnLines == 0) {
      _logger.hold();
      out.write(_hideCursor);
    } else {
      out.write('\x1b[${_drawnLines}A\r\x1b[J');
    }
    out.write('${lines.join('\n')}\n');
    _drawnLines = lines.length;
    _logger.writeThrough(out.toString());
  }

  /// Clears what [draw] drew and shows the cursor again.
  void close() {
    // A cursor move by 0 lines moves it by 1.
    final clear = _drawnLines == 0 ? '' : '\x1b[${_drawnLines}A\r\x1b[J';
    _logger
      ..writeThrough('$clear$_showCursor')
      ..release();
    _drawnLines = 0;
  }

  static const _hideCursor = '\x1b[?25l';
  static const _showCursor = '\x1b[?25h';
}

typedef TerminalSize = ({int lines, int columns});

/// A key the test tree reacts to.
enum TreeKey {
  up,
  down,
  left,
  right,
  enter,

  /// Space. Marks a test file in a tree that runs several, and acts as
  /// [enter] in one that picks a single file.
  mark,
  cancel,
  other;

  /// The keys in [bytes] read from a terminal in raw mode. Arrow keys arrive
  /// as escape sequences, and a lone escape is the Esc key.
  static List<TreeKey> parse(List<int> bytes) {
    const esc = 0x1b;
    final keys = <TreeKey>[];
    var i = 0;
    while (i < bytes.length) {
      final byte = bytes[i];
      if (byte == esc) {
        final isSequence =
            i + 2 < bytes.length &&
            (bytes[i + 1] == 0x5b || bytes[i + 1] == 0x4f);
        if (!isSequence) {
          keys.add(cancel);
          i++;
          continue;
        }
        keys.add(switch (String.fromCharCode(bytes[i + 2])) {
          'A' => up,
          'B' => down,
          'C' => right,
          'D' => left,
          _ => other,
        });
        i += 3;
        continue;
      }
      keys.add(switch (String.fromCharCode(byte)) {
        '\r' || '\n' => enter,
        ' ' => mark,
        'k' => up,
        'j' => down,
        'h' => left,
        'l' => right,
        'q' || 'Q' => cancel,
        _ => other,
      });
      i++;
    }
    return keys;
  }
}

enum TreeOutcome { redraw, chosen, cancelled }

class _Directory {
  _Directory(this.name, this.parent);

  final String name;
  final _Directory? parent;
  final directories = <String, _Directory>{};
  final files = <String>[];

  String get path =>
      parent == null || parent!.path.isEmpty ? name : '${parent!.path}/$name';

  /// Subdirectories, then files, each in alphabetical order.
  List<Object> get children => [
    ...directories.values.sortedBy((directory) => directory.name),
    ...files.sorted(),
  ];
}

/// The test files of a project as a tree of directories that fold, with a
/// cursor on one row.
///
/// A [multiSelect] tree marks test files with Space and runs the marked ones
/// with Enter.
class TestTree {
  TestTree(List<String> testFiles, {String? current, this.multiSelect = false})
    : _current = current {
    var root = _Directory('', null);
    for (final file in testFiles) {
      final segments = _segments(file);
      var directory = root;
      for (final segment in segments.take(segments.length - 1)) {
        directory = directory.directories.putIfAbsent(
          segment,
          () => _Directory(segment, directory),
        );
      }
      directory.files.add(file);
    }
    while (root.files.isEmpty && root.directories.length == 1) {
      root = root.directories.values.single;
    }
    _root = root;

    if (current != null) {
      for (
        var directory = _directoryOf(current);
        directory != null && directory != _root;
        directory = directory.parent
      ) {
        _expanded.add(directory);
      }
    }
    final currentRow = _rows.indexWhere((row) => row.node == current);
    _cursor = max(0, currentRow);
  }

  final bool multiSelect;
  late final _Directory _root;
  final String? _current;
  final _expanded = <_Directory>{};
  final _marked = <String>{};
  var _cursor = 0;
  var _scroll = 0;

  /// The test file picked with Enter on its row.
  String? chosen;

  /// The test files picked with Enter: the marked ones, or else [chosen].
  List<String> chosenFiles = const [];

  /// The marked test files, in the order the tree lists them.
  List<String> get marked => files.where(_marked.contains).toList();

  /// Every test file, in the order the tree lists them.
  List<String> get files => _filesIn(_root);

  List<String> _filesIn(_Directory directory) => [
    for (final row in _allRows(directory, 0, expandAll: true))
      if (row.node case final String file) file,
  ];

  /// The tree with every directory unfolded and every test file numbered as
  /// [files] orders them.
  List<String> numberedLines() {
    var number = 0;
    return [
      if (_root.path.isNotEmpty) '${_root.path}/',
      for (final row in _allRows(_root, 0, expandAll: true))
        switch (row.node) {
          final String file => '${'  ' * row.depth}${++number} ${_name(file)}',
          final _Directory directory => '${'  ' * row.depth}${directory.name}/',
          _ => '',
        },
    ];
  }

  List<_Row> get _rows => _allRows(_root, 0, expandAll: false).toList();

  Iterable<_Row> _allRows(
    _Directory directory,
    int depth, {
    required bool expandAll,
  }) sync* {
    for (final child in directory.children) {
      yield _Row(child, depth);
      if (child is _Directory && (expandAll || _expanded.contains(child))) {
        yield* _allRows(child, depth + 1, expandAll: expandAll);
      }
    }
  }

  _Directory? _directoryOf(String file) {
    final segments = _segments(file);
    _Directory? directory = _root;
    final rootDepth = _root.path.isEmpty ? 0 : _root.path.split('/').length;
    for (final segment in segments.take(segments.length - 1).skip(rootDepth)) {
      directory = directory?.directories[segment];
    }
    return directory;
  }

  TreeOutcome onKey(TreeKey key) {
    final rows = _rows;
    final node = rows[_cursor].node;
    switch (key) {
      case TreeKey.up:
        _cursor = max(0, _cursor - 1);
      case TreeKey.down:
        _cursor = min(rows.length - 1, _cursor + 1);
      case TreeKey.right:
        if (node is _Directory) {
          if (!_expanded.add(node) && node.children.isNotEmpty) {
            _cursor++;
          }
        }
      case TreeKey.left:
        if (node is _Directory && _expanded.remove(node)) {
          break;
        }
        final parent = node is _Directory
            ? node.parent
            : _directoryOf(node as String);
        final parentRow = rows.indexWhere((row) => row.node == parent);
        if (parentRow != -1) {
          _cursor = parentRow;
        }
      case TreeKey.mark when !multiSelect:
        return onKey(TreeKey.enter);
      case TreeKey.mark:
        final files = node is _Directory ? _filesIn(node) : [node as String];
        if (files.every(_marked.contains)) {
          _marked.removeAll(files);
        } else {
          _marked.addAll(files);
        }
      case TreeKey.enter when _marked.isNotEmpty:
        chosenFiles = marked;
        return TreeOutcome.chosen;
      case TreeKey.enter:
        if (node is String) {
          chosen = node;
          chosenFiles = [node];
          return TreeOutcome.chosen;
        }
        final directory = node as _Directory;
        if (!_expanded.remove(directory)) {
          _expanded.add(directory);
        }
      case TreeKey.cancel:
        return TreeOutcome.cancelled;
      case TreeKey.other:
        break;
    }
    return TreeOutcome.redraw;
  }

  /// The tree as at most [height] terminal lines of at most [width]
  /// characters: a title, the rows around the cursor, and the keys. Lines
  /// that do not fit go first, the cursor row last.
  List<String> render({required int height, int? width}) {
    final rows = _rows;
    final maxHeight = max(1, height);
    final fits = rows.length + 2 <= maxHeight;
    final showTitle = maxHeight >= 2;
    final showKeys = maxHeight >= 3;
    final showMore = !fits && maxHeight >= 5;
    final maxRows = fits
        ? rows.length
        : maxHeight -
              (showTitle ? 1 : 0) -
              (showKeys ? 1 : 0) -
              (showMore ? 2 : 0);
    if (_cursor < _scroll) {
      _scroll = _cursor;
    } else if (_cursor >= _scroll + maxRows) {
      _scroll = _cursor - maxRows + 1;
    }
    _scroll = max(0, min(_scroll, rows.length - maxRows));
    final visible = rows.skip(_scroll).take(maxRows);

    final lines = [
      if (showTitle) styleBold.wrap(_title)!,
      if (showMore && _scroll > 0) darkGray.wrap('  ↑ $_scroll more')!,
      for (final (i, row) in visible.indexed) _renderRow(row, _scroll + i),
      if (showMore && _scroll + maxRows < rows.length)
        darkGray.wrap('  ↓ ${rows.length - _scroll - maxRows} more')!,
      if (showKeys)
        darkGray.wrap(
          multiSelect
              ? '↑↓ move  ←→ fold  Space mark  Enter run  Esc cancel  ·  '
                    '${_marked.length} marked'
              : '↑↓ move  ←→ fold  Enter run  Esc cancel',
        )!,
    ];
    if (width == null) {
      return lines;
    }
    return [for (final line in lines) _truncate(line, max(1, width))];
  }

  static final _escape = RegExp('\x1b\\[[0-9;?]*[A-Za-z]');

  /// [line] cut to [width] characters, not counting ANSI escapes. A cut line
  /// ends with `…` and resets the style it may have cut off.
  static String _truncate(String line, int width) {
    final visible = line.replaceAll(_escape, '').runes.length;
    if (visible <= width) {
      return line;
    }
    final out = StringBuffer();
    var styled = false;
    var kept = 0;
    var i = 0;
    while (i < line.length && kept < width - 1) {
      if (_escape.matchAsPrefix(line, i) case final escape?) {
        out.write(escape[0]);
        styled = true;
        i = escape.end;
        continue;
      }
      final unit = line.codeUnitAt(i);
      final length = unit >= 0xd800 && unit < 0xdc00 ? 2 : 1;
      out.write(line.substring(i, min(line.length, i + length)));
      i += length;
      kept++;
    }
    out.write(styled ? '…\x1b[0m' : '…');
    return out.toString();
  }

  String get _title => switch ((multiSelect, _root.path)) {
    (false, '') => 'Switch test file',
    (false, final path) => '$path/',
    (true, '') => 'Choose test files to run',
    (true, final path) => 'Choose test files to run from $path/',
  };

  String _renderRow(_Row row, int index) {
    final indent = '  ' * row.depth;
    final label = switch (row.node) {
      final _Directory directory =>
        '${_expanded.contains(directory) ? '▾' : '▸'} '
            '${_markOf(_filesIn(directory))}${directory.name}/',
      final String file =>
        '  ${_markOf([file])}${_name(file)}'
            '${file == _current ? darkGray.wrap(' (running)') : ''}',
      _ => '',
    };
    if (index == _cursor) {
      return '${lightCyan.wrap('❯')} $indent${styleBold.wrap(label)}';
    }
    return '  $indent$label';
  }

  /// Whether none, some or all of [files] are marked, as the start of a row.
  String _markOf(List<String> files) {
    if (!multiSelect) {
      return '';
    }
    final marked = files.where(_marked.contains).length;
    if (marked == 0) {
      return '○ ';
    }
    return marked == files.length ? '${lightGreen.wrap('◉')} ' : '◐ ';
  }

  static String _name(String file) => _segments(file).last;

  /// A Windows host names test files with backslashes.
  static List<String> _segments(String file) => file.split(RegExp(r'[/\\]'));
}

class _Row {
  const _Row(this.node, this.depth);

  /// A [_Directory], or a test file's path.
  final Object node;
  final int depth;
}
