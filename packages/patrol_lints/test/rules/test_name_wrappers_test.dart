import 'package:patrol_lints/src/rules/patrol_test_names.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import '../support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(SlashThroughWrappersTest);
    defineReflectiveTests(UniqueThroughWrappersTest);
    defineReflectiveTests(TooLongThroughWrappersTest);
  });
}

/// Helpers that wrap `patrolTest` and `group` in different ways, in another
/// file than the tests, like a shared `common.dart`.
const _helpers = r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void appTest(
  String description,
  Future<void> Function(PatrolIntegrationTester $) body, {
  dynamic tags,
}) {
  patrolTest('app: $description', ($) async {
    await body($);
  }, tags: tags);
}

void featureTest({
  required Future<void> Function(PatrolIntegrationTester $) body,
  required String title,
}) => patrolTest(title, body);

void smokeTest(
  String name,
  Future<void> Function(PatrolIntegrationTester $) body,
) => appTest('smoke $name', body);

void slashedTest(
  String name,
  Future<void> Function(PatrolIntegrationTester $) body,
) => patrolTest('app/$name', body);

void timedTest(
  String name,
  Future<void> Function(PatrolIntegrationTester $) body,
) => patrolTest('$name ${DateTime.now()}', body);

void feature(String name, void Function() body) => group('feature $name', body);
''';

abstract class _WrapperTest extends PatrolRuleTest {
  @override
  void setUp() {
    super.setUp();
    newFile('$testPackageRootPath/lib/common.dart', _helpers);
  }
}

@reflectiveTest
class SlashThroughWrappersTest extends _WrapperTest {
  @override
  void setUp() {
    rule = AvoidSlashInPatrolTestNames();
    super.setUp();
  }

  Future<void> test_flagged() => assertMarked(r'''
import 'package:test/common.dart';

void main() {
  appTest([!'login/flow'!], ($) async {});
  featureTest(title: [!'a/b'!], body: ($) async {});
  smokeTest([!'c/d'!], ($) async {});
  slashedTest([!'e'!], ($) async {});
  feature([!'f/g'!], () {});
}
''');

  Future<void> test_without_slash_ignored() => assertNoDiagnostics(r'''
import 'package:test/common.dart';

void main() {
  appTest('login', ($) async {});
  featureTest(title: 'a', body: ($) async {});
  timedTest('b', ($) async {});
}
''');
}

@reflectiveTest
class UniqueThroughWrappersTest extends _WrapperTest {
  @override
  void setUp() {
    rule = UniquePatrolTestNames();
    super.setUp();
  }

  Future<void> test_flagged() => assertMarked(r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:test/common.dart';

void main() {
  appTest('login', ($) async {});
  appTest([!'login'!], ($) async {});
  patrolTest('app: logout', ($) async {});
  appTest([!'logout'!], ($) async {});
  featureTest(title: 'a', body: ($) async {});
  patrolTest([!'a'!], ($) async {});
  feature('x', () {});
  group([!'feature x'!], () {});
}
''');

  Future<void> test_different_full_names_ignored() => assertNoDiagnostics(r'''
import 'package:patrol/patrol.dart';
import 'package:test/common.dart';

void main() {
  appTest('login', ($) async {});
  patrolTest('login', ($) async {});
  smokeTest('login', ($) async {});
  timedTest('a', ($) async {});
  timedTest('a', ($) async {});
}
''');
}

@reflectiveTest
class TooLongThroughWrappersTest extends _WrapperTest {
  @override
  String get testFilePath =>
      '$testPackageRootPath/patrol_test/features/login_test.dart';

  @override
  void setUp() {
    rule = PatrolTestNameTooLong();
    super.setUp();
  }

  // features.login_test + feature + 'feature g' + 'app: smoke ' + name.
  Future<void> test_prefixes_counted() => assertMarked('''
import 'package:test/common.dart';

void main() {
  feature('g', () {
    smokeTest([!'${'a' * 160}'!], (\$) async {});
    smokeTest('${'a' * 140}', (\$) async {});
  });
}
''');
}
