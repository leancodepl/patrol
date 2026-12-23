import 'package:patrol_lints/src/rules/avoid_binding_init_in_patrol_tests.dart';
import 'package:patrol_lints/src/rules/avoid_flutter_error_override_in_patrol_tests.dart';
import 'package:patrol_lints/src/rules/avoid_run_app_in_patrol_tests.dart';
import 'package:patrol_lints/src/rules/avoid_test_widgets_in_patrol_tests.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import '../support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(AvoidTestWidgetsInPatrolTestsTest);
    defineReflectiveTests(AvoidBindingInitInPatrolTestsTest);
    defineReflectiveTests(AvoidRunAppInPatrolTestsTest);
    defineReflectiveTests(AvoidFlutterErrorOverrideInPatrolTestsTest);
  });
}

@reflectiveTest
class AvoidTestWidgetsInPatrolTestsTest extends PatrolRuleTest {
  @override
  String get testFilePath => '$testPackageRootPath/patrol_test/app_test.dart';

  @override
  void setUp() {
    rule = AvoidTestWidgetsInPatrolTests();
    super.setUp();
    registerFix(
      AvoidTestWidgetsInPatrolTests.code,
      AvoidTestWidgetsInPatrolTestsFix.new,
    );
  }

  Future<void> test_rewritten_to_patrol_test() => assertFixed(
    r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('a', ($) async {});
  [!testWidgets!]('t', (WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.tap(find.text('a'));
  }, tags: ['smoke']);
}
''',
    r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('a', ($) async {});
  patrolTest('t', ($) async {
    await $.tester.pumpAndSettle();
    await $.tester.tap(find.text('a'));
  }, tags: ['smoke']);
}
''',
  );

  Future<void> test_no_fix_for_unsupported_arguments() => assertNoFix('''
import 'package:flutter_test/flutter_test.dart';
// ignore: unused_import
import 'package:patrol/patrol.dart';

void main() {
  [!testWidgets!]('t', (tester) async {}, retry: 2);
}
''');

  Future<void> test_without_patrol_ignored() => assertNoDiagnostics('''
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('t', (tester) async {});
}
''');
}

@reflectiveTest
class AvoidBindingInitInPatrolTestsTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = AvoidBindingInitInPatrolTests();
    super.setUp();
    registerFix(
      AvoidBindingInitInPatrolTests.code,
      AvoidBindingInitInPatrolTestsFix.new,
    );
  }

  Future<void> test_removed() => assertFixed(
    r'''
import 'package:flutter/widgets.dart';
import 'package:integration_test/integration_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  [!IntegrationTestWidgetsFlutterBinding.ensureInitialized()!];
  patrolTest('t', ($) async {
    [!WidgetsFlutterBinding.ensureInitialized()!];
    await $.pumpWidgetAndSettle(const Text('a'));
  });
}
''',
    r'''
import 'package:flutter/widgets.dart';
import 'package:integration_test/integration_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $.pumpWidgetAndSettle(const Text('a'));
  });
}
''',
  );

  Future<void> test_without_patrol_ignored() => assertNoDiagnostics('''
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
}
''');
}

@reflectiveTest
class AvoidRunAppInPatrolTestsTest extends PatrolRuleTest {
  @override
  String get testFilePath => '$testPackageRootPath/patrol_test/app_test.dart';

  @override
  void setUp() {
    rule = AvoidRunAppInPatrolTests();
    super.setUp();
    registerFix(AvoidRunAppInPatrolTests.code, AvoidRunAppInPatrolTestsFix.new);
  }

  Future<void> test_replaced() => assertFixed(
    r'''
import 'package:flutter/widgets.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    [!runApp(const Text('a'))!];
  });
}
''',
    r'''
import 'package:flutter/widgets.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $.pumpWidgetAndSettle(const Text('a'));
  });
}
''',
  );

  Future<void> test_no_fix_without_dollar() => assertNoFix('''
import 'package:flutter/widgets.dart';
// ignore: unused_import
import 'package:patrol/patrol.dart';

void createApp() {
  [!runApp(const Text('a'))!];
}
''');
}

@reflectiveTest
class AvoidFlutterErrorOverrideInPatrolTestsTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = AvoidFlutterErrorOverrideInPatrolTests();
    super.setUp();
  }

  Future<void> test_flagged() => assertMarked(r'''
import 'package:flutter/foundation.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    [!FlutterError.onError!] = (details) {};
  });
}
''');

  Future<void> test_without_patrol_ignored() => assertNoDiagnostics('''
import 'package:flutter/foundation.dart';

void main() {
  FlutterError.onError = (details) {};
}
''');
}
