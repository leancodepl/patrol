import 'package:patrol_lints/src/rules/avoid_hardcoded_delays.dart';
import 'package:patrol_lints/src/rules/avoid_redundant_waits.dart';
import 'package:patrol_lints/src/rules/patrol_test_file_not_found.dart';
import 'package:patrol_lints/src/rules/patrol_test_names.dart';
import 'package:patrol_lints/src/rules/prefer_permission_helpers.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import '../support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(AvoidSlashInPatrolTestNamesTest);
    defineReflectiveTests(UniquePatrolTestNamesTest);
    defineReflectiveTests(PatrolTestFileNotFoundTest);
    defineReflectiveTests(PatrolTestFileFoundTest);
    defineReflectiveTests(PatrolTestFileCustomConfigTest);
    defineReflectiveTests(AvoidRedundantWaitsTest);
    defineReflectiveTests(AvoidHardcodedDelaysTest);
    defineReflectiveTests(PreferPermissionHelpersTest);
  });
}

@reflectiveTest
class AvoidSlashInPatrolTestNamesTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = AvoidSlashInPatrolTestNames();
    super.setUp();
  }

  Future<void> test_flagged() => assertMarked(r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  final n = 1;
  group([!'login/logout'!], () {
    patrolTest([!'opens a/b'!], ($) async {});
    patrolTest([!'user $n/2'!], ($) async {});
    patrolTest('logs in', ($) async {});
  });
}
''');
}

@reflectiveTest
class UniquePatrolTestNamesTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = UniquePatrolTestNames();
    super.setUp();
  }

  Future<void> test_flagged() => assertMarked(r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('logs in', ($) async {});
  patrolTest([!'logs in'!], ($) async {});
  patrolTest('a', ($) async {}, variant: 1);
  patrolTest('a', ($) async {}, variant: 2);
  group('g', () {
    patrolTest('logs in', ($) async {});
  });
}
''');
}

const _testWithoutSuffix = r'''
import 'package:patrol/patrol.dart';

void [!main!]() {
  patrolTest('t', ($) async {});
}
''';

@reflectiveTest
class PatrolTestFileNotFoundTest extends PatrolRuleTest {
  @override
  String get testFilePath => '$testPackageRootPath/patrol_test/login.dart';

  @override
  void setUp() {
    rule = PatrolTestFileNotFound();
    super.setUp();
  }

  Future<void> test_flagged() => assertMarked(_testWithoutSuffix);

  Future<void> test_helper_without_tests_ignored() => assertNoDiagnostics('''
import 'package:patrol/patrol.dart';

void testApp(String name, Future<void> Function(PatrolIntegrationTester) body) {
  patrolTest(name, body);
}
''');
}

@reflectiveTest
class PatrolTestFileFoundTest extends PatrolRuleTest {
  @override
  String get testFilePath => '$testPackageRootPath/patrol_test/login_test.dart';

  @override
  void setUp() {
    rule = PatrolTestFileNotFound();
    super.setUp();
  }

  Future<void> test_ignored() => assertNoDiagnostics(r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {});
}
''');
}

@reflectiveTest
class PatrolTestFileCustomConfigTest extends PatrolRuleTest {
  @override
  String get testFilePath =>
      '$testPackageRootPath/integration_test/login_test.dart';

  @override
  void setUp() {
    rule = PatrolTestFileNotFound();
    super.setUp();
    newPubspecYamlFile(testPackageRootPath, '''
name: test
patrol:
  test_directory: integration_test
  test_file_suffix: _e2e.dart
''');
  }

  Future<void> test_flagged() => assertMarked(_testWithoutSuffix);
}

@reflectiveTest
class AvoidRedundantWaitsTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = AvoidRedundantWaits();
    super.setUp();
    registerFix(AvoidRedundantWaits.code, AvoidRedundantWaitsFix.new);
  }

  Future<void> test_removed() => assertFixed(
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    [!await $(#login).waitUntilVisible();!]
    await $(#login).tap();
    [!await $(#email).waitUntilExists();!]
    await $(#email).enterText('a');
  });
}
''',
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $(#login).tap();
    await $(#email).enterText('a');
  });
}
''',
  );

  Future<void> test_needed_waits_ignored() => assertNoDiagnostics(r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $(#home).waitUntilVisible();
    await $(#login).tap();
    await $(#list).waitUntilVisible(timeout: const Duration(seconds: 30));
    await $(#list).tap();
    await $(#item).waitUntilVisible();
    await $(#item).scrollTo();
    await $(#done).waitUntilVisible();
  });
}
''');
}

@reflectiveTest
class AvoidHardcodedDelaysTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = AvoidHardcodedDelays();
    super.setUp();
  }

  Future<void> test_flagged() => assertMarked(r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await [!Future<void>.delayed(const Duration(seconds: 2))!];
  });
}

Future<void> notATest() => Future<void>.delayed(const Duration(seconds: 1));
''');
}

@reflectiveTest
class PreferPermissionHelpersTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPermissionHelpers();
    super.setUp();
    registerFix(PreferPermissionHelpers.code, PreferPermissionHelpersFix.new);
  }

  Future<void> test_replaced() => assertFixed(
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await [!$.platform.mobile.tap(Selector(text: 'While using the app'))!];
    await [!$.platform.tap(Selector(text: 'Only this time'))!];
    await [!$.platform.ios.tap(const IOSSelector(label: 'Don’t Allow'), appId: 'com.apple.springboard')!];
    await [!$.platform.android.tap(const AndroidSelector(text: 'Allow'))!];
  });
}
''',
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $.platform.mobile.grantPermissionWhenInUse();
    await $.platform.mobile.grantPermissionOnlyThisTime();
    await $.platform.mobile.denyPermission();
    await $.platform.mobile.grantPermissionWhenInUse();
  });
}
''',
  );

  Future<void> test_other_taps_ignored() => assertNoDiagnostics(r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $.platform.mobile.tap(Selector(text: 'OK'));
    await $.platform.mobile.tap(Selector(text: 'Allow', resourceId: 'x'));
    await $.platform.ios.tap(const IOSSelector(text: 'Allow'), appId: 'com.apple.Preferences');
    await $.platform.mobile.tap(Selector(text: 'Allow'), timeout: Duration.zero);
  });
}
''');
}
