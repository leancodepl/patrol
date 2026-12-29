import 'package:patrol_lints/src/rules/prefer_patrol_actions.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import '../support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(PreferPatrolActionsTest);
  });
}

@reflectiveTest
class PreferPatrolActionsTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolActions();
    super.setUp();
    registerFix(PreferPatrolActions.code, PreferPatrolActionsFix.new);
  }

  Future<void> test_actions() => assertFixed(
    r'''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    final Finder finder = find.text('x');
    await [!$.tester.pumpWidget(const Text('a'))!];
    await [!$.tester.tap(find.byKey(const Key('login')))!];
    await [!$.tester.enterText(find.byType(Text), 'mail')!];
    await [!$.tester.longPress(finder)!];
    await [!$.tester.tap($(#a))!];
    await [!$.tester.pump()!];
    await [!$.tester.pumpAndSettle()!];
  });
}
''',
    r'''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    final Finder finder = find.text('x');
    await $.pumpWidget(const Text('a'));
    await $(#login).tap();
    await $(Text).enterText('mail');
    await $(finder).longPress();
    await $(#a).tap();
    await $.pump();
    await $.pumpAndSettle();
  });
}
''',
  );

  Future<void> test_local_dollar_in_widget_test() => assertFixed(
    r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

void main() {
  testWidgets('t', (tester) async {
    final $ = PatrolTester(tester: tester);
    await [!tester.tap(find.text('a'))!];
    await [!tester.pumpAndSettle()!];
    await $(#b).tap();
  });
}
''',
    r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

void main() {
  testWidgets('t', (tester) async {
    final $ = PatrolTester(tester: tester);
    await $('a').tap();
    await $.pumpAndSettle();
    await $(#b).tap();
  });
}
''',
  );

  Future<void> test_not_equivalent_ignored() => assertNoDiagnostics(r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $.tester.tap(find.text('a'), warnIfMissed: false);
    final frames = await $.tester.pumpAndSettle();
  });
  testWidgets('t', (tester) async {
    await tester.tap(find.text('a'));
  });
}
''');
}
