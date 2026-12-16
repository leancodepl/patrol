import 'package:patrol_lints/src/rules/prefer_patrol_finders.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import '../support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(PreferPatrolFindersTest);
  });
}

@reflectiveTest
class PreferPatrolFindersTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolFinders();
    super.setUp();
    registerFix(PreferPatrolFinders.code, PreferPatrolFindersFix.new);
  }

  Future<void> test_in_patrol_test() => assertFixed(
    r'''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    expect([!find.text('a')!], findsOneWidget);
    expect([!find.byKey(const Key('b'))!], findsOneWidget);
    expect([!find.descendant(of: find.byType(Scaffold), matching: find.text('c'))!], findsOneWidget);
  });
}
''',
    r'''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    expect($('a'), findsOneWidget);
    expect($(#b), findsOneWidget);
    expect($(Scaffold).$('c'), findsOneWidget);
  });
}
''',
  );

  Future<void> test_in_widget_test_and_module() => assertFixed(
    r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

class LoginModule {
  LoginModule(this.$);

  final PatrolTester $;

  void check() => expect([!find.text('a')!], findsOneWidget);
}

void main() {
  patrolWidgetTest('t', ($) async {
    expect([!find.text('b')!], findsOneWidget);
  });
}
''',
    r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

class LoginModule {
  LoginModule(this.$);

  final PatrolTester $;

  void check() => expect($('a'), findsOneWidget);
}

void main() {
  patrolWidgetTest('t', ($) async {
    expect($('b'), findsOneWidget);
  });
}
''',
  );

  Future<void> test_local_dollar_in_widget_and_golden_tests() => assertFixed(
    r'''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

void main() {
  testWidgets('golden', (tester) async {
    final $ = PatrolTester(tester: tester);
    await $.pumpWidget(const Scaffold());
    await expectLater([!find.byType(Scaffold)!], matchesGoldenFile('a.png'));
  });
  testWidgets('t', (tester) async {
    final $ = PatrolTester(tester: tester);
    await $.pump();
    await tester.runAsync(() async {
      expect([!find.text('a')!], findsOneWidget);
    });
  });
}
''',
    r'''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

void main() {
  testWidgets('golden', (tester) async {
    final $ = PatrolTester(tester: tester);
    await $.pumpWidget(const Scaffold());
    await expectLater($(Scaffold), matchesGoldenFile('a.png'));
  });
  testWidgets('t', (tester) async {
    final $ = PatrolTester(tester: tester);
    await $.pump();
    await tester.runAsync(() async {
      expect($('a'), findsOneWidget);
    });
  });
}
''',
  );

  Future<void> test_top_level_dollar() => assertFixed(
    r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

late PatrolTester $;

void main() {
  setUp(() => expect([!find.text('a')!], findsOneWidget));
}
''',
    r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

late PatrolTester $;

void main() {
  setUp(() => expect($('a'), findsOneWidget));
}
''',
  );

  Future<void> test_local_dollar_declared_later_ignored() =>
      assertNoDiagnostics(r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

void main() {
  testWidgets('t', (tester) async {
    expect(find.text('a'), findsOneWidget);
    final $ = PatrolTester(tester: tester);
    await $.pump();
  });
  testWidgets('t', (tester) async {
    final $ = 1;
    expect(find.text('a'), $);
  });
}
''');

  Future<void> test_without_dollar_ignored() => assertNoDiagnostics('''
import 'package:flutter_test/flutter_test.dart';

Finder loginButton() => find.text('Log in');

void main() {
  testWidgets('t', (tester) async {
    expect(find.text('a'), findsOneWidget);
  });
}
''');

  Future<void> test_handled_by_other_rules_ignored() => assertNoDiagnostics(r'''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $(find.text('a')).tap();
    await $(Scaffold).$(find.text('a')).tap();
    await $.tester.tap(find.text('a'));
    expect(find.text('a', skipOffstage: false), findsOneWidget);
  });
}
''');
}
