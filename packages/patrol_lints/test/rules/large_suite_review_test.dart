import 'package:patrol_lints/src/rules/avoid_binding_init_in_patrol_tests.dart';
import 'package:patrol_lints/src/rules/avoid_run_app_in_patrol_tests.dart';
import 'package:patrol_lints/src/rules/patrol_test_file_not_found.dart';
import 'package:patrol_lints/src/rules/prefer_cross_platform_selector.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_finder_shorthand.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_set_up.dart';
import 'package:patrol_lints/src/rules/prefer_permission_helpers.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import '../support.dart';

/// Regression tests for problems found by running the rules on a larger app.
void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(SelectorContextTypeTest);
    defineReflectiveTests(SetUpInUnitTestTest);
    defineReflectiveTests(SetUpWithWrapperTest);
    defineReflectiveTests(SettingsPermissionOptionTest);
    defineReflectiveTests(FileNotFoundThroughWrapperTest);
    defineReflectiveTests(ShorthandMessageTest);
    defineReflectiveTests(PrefixedRunAppTest);
    defineReflectiveTests(PrefixedBindingInitTest);
  });
}

/// A shared helper file that exports `package:patrol` and wraps `patrolTest`,
/// also through an import prefix.
const _common = r'''
import 'package:patrol/patrol.dart' as p;

export 'package:patrol/patrol.dart';

void appTest(
  String name,
  Future<void> Function(p.PatrolIntegrationTester $) body,
) => p.patrolTest(name, body);
''';

@reflectiveTest
class SelectorContextTypeTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferCrossPlatformSelector();
    super.setUp();
    registerFix(
      PreferCrossPlatformSelector.code,
      PreferCrossPlatformSelectorFix.new,
    );
  }

  static const _selector =
      "MobileSelector(android: AndroidSelector(text: 'a'), ios: IOSSelector(label: 'a'))";

  Future<void> _assertNoFix(String declaration) => assertNoFix('''
import 'package:patrol/patrol.dart';

$declaration
''');

  Future<void> test_no_fix_for_getter() =>
      _assertNoFix('MobileSelector get title => [!$_selector!];');

  Future<void> test_no_fix_for_return() =>
      _assertNoFix('MobileSelector title() { return [!$_selector!]; }');

  Future<void> test_no_fix_for_future() =>
      _assertNoFix('Future<MobileSelector> title() async => [!$_selector!];');

  Future<void> test_no_fix_for_typed_variable() =>
      _assertNoFix('MobileSelector title = [!$_selector!];');

  Future<void> test_no_fix_for_inferred_variable() =>
      _assertNoFix('final title = [!$_selector!];');

  Future<void> test_no_fix_for_parameter() => _assertNoFix('''
void show({required MobileSelector title}) {}
void main() => show(title: [!$_selector!]);
''');

  Future<void> test_fixed_for_compound_selector() => assertFixed(
    '''
import 'package:patrol/patrol.dart';

CompoundSelector get title => [!$_selector!];
CompoundSelector name = [!$_selector!];
Future<CompoundSelector> later() async { return [!$_selector!]; }
''',
    '''
import 'package:patrol/patrol.dart';

CompoundSelector get title => Selector(text: 'a');
CompoundSelector name = Selector(text: 'a');
Future<CompoundSelector> later() async { return Selector(text: 'a'); }
''',
  );
}

/// A unit test that imports `package:patrol` only through a shared helper.
@reflectiveTest
class SetUpInUnitTestTest extends PatrolRuleTest {
  @override
  String get testFilePath => '$testPackageRootPath/test/unit_test.dart';

  @override
  void setUp() {
    rule = PreferPatrolSetUp();
    super.setUp();
    newFile('$testPackageRootPath/lib/common.dart', _common);
  }

  Future<void> test_ignored() => assertNoDiagnostics('''
// ignore_for_file: unused_import
import 'package:flutter_test/flutter_test.dart';
import 'package:test/common.dart';

void main() {
  setUp(() {});
}
''');
}

@reflectiveTest
class SetUpWithWrapperTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolSetUp();
    super.setUp();
    newFile('$testPackageRootPath/lib/common.dart', _common);
  }

  Future<void> test_flagged() => assertMarked(r'''
import 'package:flutter_test/flutter_test.dart' as ft;
import 'package:test/common.dart';

void main() {
  ft.[!setUp!](() {});
  appTest('t', ($) async {});
}
''');
}

@reflectiveTest
class SettingsPermissionOptionTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPermissionHelpers();
    super.setUp();
  }

  Future<void> test_ignored() => assertNoDiagnostics(r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $.platform.mobile.tap(Selector(text: 'Allow only while using the app'));
  });
}
''');
}

@reflectiveTest
class FileNotFoundThroughWrapperTest extends PatrolRuleTest {
  @override
  String get testFilePath => '$testPackageRootPath/patrol_test/login.dart';

  @override
  void setUp() {
    rule = PatrolTestFileNotFound();
    super.setUp();
    newFile('$testPackageRootPath/lib/common.dart', _common);
  }

  Future<void> test_flagged() => assertMarked(r'''
import 'package:test/common.dart';

void [!main!]() {
  appTest('t', ($) async {});
}
''');
}

@reflectiveTest
class ShorthandMessageTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolFinderShorthand();
    super.setUp();
  }

  Future<void> test_message() async {
    const code = r'''
import 'package:flutter/widgets.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    final finder = $(#a);
    await $(finder).tap();
    await $(Key('b')).tap();
  });
}
''';
    await assertDiagnostics(code, [
      lint(
        code.indexOf('finder).tap'),
        6,
        messageContainsAll: [
          r'`finder` is already a `PatrolFinder`, use it without `$()`.',
        ],
        correctionContains: r'Replace `$(finder)` with `finder`.',
      ),
      lint(
        code.indexOf("Key('b')"),
        8,
        messageContainsAll: [r'Pass this to `$()` in its shorter form: `#b`.'],
        correctionContains: 'Replace it with `#b`.',
      ),
    ]);
  }
}

@reflectiveTest
class PrefixedRunAppTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = AvoidRunAppInPatrolTests();
    super.setUp();
    registerFix(AvoidRunAppInPatrolTests.code, AvoidRunAppInPatrolTestsFix.new);
  }

  Future<void> test_replaced() => assertFixed(
    r'''
import 'package:flutter/widgets.dart' as m;
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    [!m.runApp(m.Text('a'))!];
  });
}
''',
    r'''
import 'package:flutter/widgets.dart' as m;
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $.pumpWidgetAndSettle(m.Text('a'));
  });
}
''',
  );
}

@reflectiveTest
class PrefixedBindingInitTest extends PatrolRuleTest {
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
import 'package:flutter/widgets.dart' as m;
import 'package:patrol/patrol.dart';

void main() {
  [!m.WidgetsFlutterBinding.ensureInitialized()!];
  patrolTest('t', ($) async {});
}
''',
    r'''
import 'package:flutter/widgets.dart' as m;
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {});
}
''',
  );
}
