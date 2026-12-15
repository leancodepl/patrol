import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:path/path.dart';

/// Exactly like example_test.dart but with an expectation that fails.
const exampleTestWithFailingContents = r'''
import 'package:flutter/material.dart';

import 'common.dart';

void main() {
  patrol(
    'This test is used to `test patrol develop`',
    ($) async {
      await createApp($);

      await $(FloatingActionButton).tap();
      expect($(#counterText).text, '1');

      await $(#textField).enterText('Hello, Flutter!');
      expect($('Hello, Flutter!'), findsOneWidget);

      await $.platform.mobile.pressHome();
      await $.platform.mobile.openApp();

      expect($(#counterText).text, '1');
      await $(FloatingActionButton).tap();

      expect($(#counterText).text, '2');
      expect($('Hello, fail here!'), findsOneWidget);
    },
  );
}
''';

/// Exactly like web/web_develop_test.dart but with an expectation that fails.
const webTestWithFailingContents = r'''
import '../common.dart';

import 'web_example_app.dart';

void main() {
  patrol('This test is used to `test patrol develop` on web', ($) async {
    await $.pumpWidgetAndSettle(const WebExampleApp());

    await Future<void>.delayed(const Duration(seconds: 1));

    expect($('This is the home page'), findsOneWidget);

    await $('Go to Page 1').scrollTo().tap();
    await $.pumpAndSettle();
    await Future<void>.delayed(const Duration(seconds: 2));

    expect($('This is Page 1'), findsOneWidget);

    await $.platform.web.goBack();
    await $.pumpAndSettle();
    await Future<void>.delayed(const Duration(seconds: 2));

    expect($('Hello, fail here!'), findsOneWidget);
  });
}
''';

/// A passing test named [name], which the skip stages put next to their
/// skipped tests. Two tests of one file need two names, since the last test is
/// found by name.
String _passingTest([
  String name = 'This test is used to `test patrol develop`',
]) =>
    '''
  patrol(
    '$name',
    (\$) async {
      await createApp(\$);

      await \$(FloatingActionButton).tap();
      expect(\$(#counterText).text, '1');
    },
  );
''';

/// Printed by a `setUp` that only skipped tests have, so it must not appear.
const skippedSetUpMarker = 'SKIPPED_TEST_SETUP_RAN';

String _testFile(String body) =>
    '''
import 'package:flutter/material.dart';

import 'common.dart';

void main() {
$body}
''';

/// The name of the test whose `setUp` throws.
const setUpThrowsTestName = 'This test has a setUp that throws';

/// Printed by the `patrolTearDown`s of an outer and an inner group, which must
/// each run once, inner first, before the end of the run.
const outerTearDownMarker = 'PATROL_OUTER_TEARDOWN_RAN';
const innerTearDownMarker = 'PATROL_INNER_TEARDOWN_RAN';

/// The name of the last test, whose `patrolTearDown` throws.
const tearDownThrowsTestName = 'This test has a patrolTearDown that throws';

/// The name of the failure entry logged for a `setUpAll` that throws.
const setUpAllFailureName = '(setUpAll)';

/// Files the test hot restarts into, in order. Each stage ends when `done`
/// holds for its output: the end of the run, or for a throwing `setUp`,
/// `setUpAll` or `patrolTearDown`, the failure entry.
final skipStages =
    <({String name, String contents, bool Function(String) done})>[
      (
        name: 'a skipped last test',
        done: _endsRun,
        contents: _testFile('''
${_passingTest()}
  patrol('This skipped test is the last one in the file', (\$) async {},
      skip: true);
'''),
      ),
      (
        name: 'a skipped test in the middle',
        done: _endsRun,
        contents: _testFile('''
${_passingTest()}
  group('skipped tests', () {
    setUp(() => print('$skippedSetUpMarker'));
    patrol('This skipped test is in the middle', (\$) async {}, skip: true);
  });
${_passingTest('This test runs after the skipped one')}'''),
      ),
      (
        name: 'a skipped group at the end',
        done: _endsRun,
        contents: _testFile('''
${_passingTest()}
  group('skipped group', () {
    setUp(() => print('$skippedSetUpMarker'));
    patrol('This test is in a skipped group', (\$) async {});
  }, skip: true);
'''),
      ),
      (
        name: 'only skipped tests',
        done: _endsRun,
        contents: _testFile(r'''
  patrol('This test is skipped', ($) async {}, skip: true);
'''),
      ),
      (
        name: 'a plain testWidgets last',
        done: _endsRun,
        contents: _testFile('''
${_passingTest()}
  testWidgets('This plain test is the last one', (tester) async {});
'''),
      ),
      (
        name: 'nested patrolTearDowns after the last test',
        done: (output) {
          final end = output.indexOf(allTestsExecuted);
          if (end < 0) {
            return false;
          }
          final beforeEnd = output.substring(0, end);
          final inner = innerTearDownMarker.allMatches(beforeEnd).toList();
          final outer = outerTearDownMarker.allMatches(beforeEnd).toList();
          return inner.length == 1 &&
              outer.length == 1 &&
              inner.single.start < outer.single.start;
        },
        contents: _testFile('''
  patrolTearDown(() => print('$outerTearDownMarker'));
  group('teardown group', () {
    patrolTearDown(() => print('$innerTearDownMarker'));
${_passingTest()}  });
'''),
      ),
      (
        name: 'a patrolTearDown that throws after the last test',
        done: (output) =>
            output.contains('❌') && output.contains(tearDownThrowsTestName),
        contents: _testFile('''
  patrolTearDown(() => throw StateError('patrolTearDown failed'));
  patrol('$tearDownThrowsTestName', (\$) async {});
'''),
      ),
      (
        name: 'a last test whose setUp throws',
        done: (output) =>
            output.contains('❌') && output.contains(setUpThrowsTestName),
        contents: _testFile('''
  setUp(() => throw StateError('setUp failed'));
  patrol('$setUpThrowsTestName', (\$) async {});
'''),
      ),
      (
        name: 'a setUpAll that throws',
        done: (output) =>
            output.contains('❌') && output.contains(setUpAllFailureName),
        contents: _testFile(r'''
  setUpAll(() => throw StateError('setUpAll failed'));
  patrol('This test never runs', ($) async {});
'''),
      ),
    ];

bool _endsRun(String output) => output.contains(allTestsExecuted);

const allTestsExecuted =
    'All tests were executed. Press "r" to start again or "q" to quit';

void main(List<String> args) async {
  _verifyWorkingDirectory();

  // On web the develop session is one long-lived `flutter run -d chrome` plus a
  // Playwright driver, and "r" hot-restarts them rather than relaunching.
  final isWeb = args.contains('--web');
  final passthroughArgs = args.where((a) => a != '--web').toList();

  final target = isWeb
      ? join('patrol_test', 'web', 'web_develop_test.dart')
      : join('patrol_test', 'example_test.dart');
  final failingContents = isWeb
      ? webTestWithFailingContents
      : exampleTestWithFailingContents;
  // Mobile builds print this once the native runner is built; on web the
  // equivalent milestone is Flutter attaching its debug service to the page.
  final buildDoneMarker = isWeb
      ? 'Debug service listening on'
      : 'Completed building';

  const afterBuildCompletedTimeout = Duration(minutes: 5, seconds: 30);
  const inactivityTimeout = Duration(minutes: 15);

  final exampleAppDirectory = io.Directory(join('..', 'e2e_app'));
  final targetFile = io.File(join(exampleAppDirectory.path, target));
  final originalContents = targetFile.readAsStringSync();

  var isFirstTestPassed = false;
  var isBrokenVersionStarted = false;
  var isBrokenRestartCompleted = false;
  var isBrokenVersionFailed = false;
  var isRestoredVersionStarted = false;
  // `output` is cleared between rounds, so remember the build marker.
  var isBuildDone = false;
  var skipStage = -1;
  var skipStageOutputStart = 0;
  Timer? inactivityTimer;
  final output = StringBuffer();

  final process = await io.Process.start(
    'patrol',
    [
      'develop',
      ...['--target', target],
      ...['--no-open-devtools'],
      if (isWeb) ...['-d', 'chrome'],
      ...passthroughArgs,
      '--verbose',
    ],
    runInShell: true,
    workingDirectory: exampleAppDirectory.path,
  );

  Never finish(int code) {
    // Always leave the repo as we found it -- this test rewrites a test file
    // that is part of the e2e suite.
    targetFile.writeAsStringSync(originalContents);
    process.stdin.add('q'.codeUnits);
    process.kill();
    io.exit(code);
  }

  process.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((msg) => print('[patrol develop] $msg'));

  process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(
    (data) {
      print('[patrol develop] $data');
      output.write(data);
      final stringOutput = output.toString();

      void startSkipStage(int stage) {
        skipStage = stage;
        skipStageOutputStart = stringOutput.length;
        targetFile.writeAsStringSync(skipStages[stage].contents);
        process.stdin.add('R'.codeUnits);
        process.stdin.flush();
      }

      if (isFirstTestPassed == false &&
          stringOutput.contains(allTestsExecuted)) {
        isFirstTestPassed = true;
      }

      // Round 1 -> 2: break the test, then hot restart. The edited code must
      // actually be picked up, which is the whole point of develop mode.
      final isReadyToBreak =
          isFirstTestPassed &&
          !isBrokenVersionStarted &&
          stringOutput.contains('Hot Restart: attached to the app');

      if (isReadyToBreak) {
        print('[test] breaking $target and hot restarting');
        targetFile.writeAsStringSync(failingContents);
        process.stdin.add('R'.codeUnits);
        process.stdin.flush();
        isBrokenVersionStarted = true;
      }

      // The previous run's teardown can dump exception reports while the
      // restart is still compiling; only the restarted run's output counts.
      if (isBrokenVersionStarted &&
          !isBrokenRestartCompleted &&
          stringOutput.contains('Restarted application')) {
        isBrokenRestartCompleted = true;
        output.clear();
        return;
      }

      final hasFailed =
          stringOutput.contains('When the exception was thrown') ||
          stringOutput.contains('Expected: exactly one matching candidate');

      if (isBrokenRestartCompleted && !isBrokenVersionFailed && hasFailed) {
        print('[test] broken version failed as expected');
        isBrokenVersionFailed = true;

        // Round 2 -> 3: restore and hot restart again. The second round is
        // what catches state carried over from the previous run -- on web the
        // page is never reloaded, so nothing resets it implicitly.
        print('[test] restoring $target and hot restarting again');
        targetFile.writeAsStringSync(originalContents);
        output.clear();
        process.stdin.add('R'.codeUnits);
        process.stdin.flush();
        isRestoredVersionStarted = true;
        return;
      }

      if (isRestoredVersionStarted &&
          skipStage == -1 &&
          stringOutput.contains(allTestsExecuted)) {
        print(
          '[test] restored version passed again after a second hot restart',
        );
        if (isWeb) {
          print('Exiting with exit code 0');
          finish(0);
        }
        // The skip stages' files import the mobile tests' common.dart.
        startSkipStage(0);
        return;
      }

      if (skipStage >= 0) {
        final stageOutput = stringOutput.substring(skipStageOutputStart);
        if (stageOutput.contains(skippedSetUpMarker)) {
          print(
            'A skipped test ran its setUp with ${skipStages[skipStage].name}',
          );
          print('Exiting with exit code 1');
          finish(1);
        }
        if (skipStages[skipStage].done(stageOutput)) {
          print('The run reported its end with ${skipStages[skipStage].name}');
          if (skipStage == skipStages.length - 1) {
            print('Exiting with exit code 0');
            finish(0);
          }
          startSkipStage(skipStage + 1);
        }
      }

      inactivityTimer?.cancel();

      isBuildDone = isBuildDone || stringOutput.contains(buildDoneMarker);
      if (isBuildDone) {
        inactivityTimer = Timer(afterBuildCompletedTimeout, () {
          print(
            '${afterBuildCompletedTimeout.inSeconds} seconds of inactivity, '
            'something went wrong...',
          );
          print('isFirstTestPassed: $isFirstTestPassed');
          print('isBrokenVersionStarted: $isBrokenVersionStarted');
          print('isBrokenRestartCompleted: $isBrokenRestartCompleted');
          print('isBrokenVersionFailed: $isBrokenVersionFailed');
          print('isRestoredVersionStarted: $isRestoredVersionStarted');
          print('skipStage: $skipStage');
          print('Running file:');
          print(targetFile.readAsStringSync());
          print('End of the running file');
          print('Exiting with exit code 1');
          finish(1);
        });
      } else {
        inactivityTimer = Timer(inactivityTimeout, () {
          print('Fifteen minutes of inactivity, something went wrong...');
          print('Exiting with exit code 1');
          finish(1);
        });
      }
    },
  );
}

void _verifyWorkingDirectory() {
  if (!io.Directory.current.path.endsWith('cli_tests')) {
    print('This test must be run from dev/cli_tests directory');
    io.exit(1);
  }
}
