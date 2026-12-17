import 'package:patrol_lints/src/rules/prefer_chained_patrol_actions.dart';
import 'package:patrol_lints/src/rules/prefer_cross_platform_selector.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_target_platform.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import '../support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(PreferChainedPatrolActionsTest);
    defineReflectiveTests(PreferPatrolTargetPlatformTest);
    defineReflectiveTests(PreferCrossPlatformSelectorTest);
  });
}

@reflectiveTest
class PreferChainedPatrolActionsTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferChainedPatrolActions();
    super.setUp();
    registerFix(
      PreferChainedPatrolActions.code,
      PreferChainedPatrolActionsFix.new,
    );
  }

  Future<void> test_awaited_future() => assertFixed(
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await [!(await $(#save).scrollTo()).tap()!];
    await [!(await $(#name).waitUntilVisible()).enterText('a', visibleTimeout: null)!];
  });
}
''',
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $(#save).scrollTo().tap();
    await $(#name).waitUntilVisible().enterText('a', visibleTimeout: null);
  });
}
''',
  );

  Future<void> test_consecutive_statements() => assertFixed(
    r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    [!await $(#save).scrollTo(view: find.byType(Text));!]
    await $(#save).tap();
    [!await $(#name).scrollTo();!]
    await $(#name).enterText('a');
  });
}
''',
    r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $(#save).scrollTo(view: find.byType(Text)).tap();
    await $(#name).scrollTo().enterText('a');
  });
}
''',
  );

  Future<void> test_other_finders_and_actions_ignored() =>
      assertNoDiagnostics(r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $(#save).scrollTo();
    await $(#other).tap();
    await $(#save).scrollTo();
    await $(#save).longPress();
    await $(#save).scrollTo().tap();
  });
}
''');
}

@reflectiveTest
class PreferPatrolTargetPlatformTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolTargetPlatform();
    super.setUp();
    registerFix(
      PreferPatrolTargetPlatform.code,
      PreferPatrolTargetPlatformFix.new,
    );
  }

  Future<void> test_skip_and_if() => assertFixed(
    r'''
// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('a', ($) async {}, skip: [!Platform.isAndroid!]);
  patrolTest('b', ($) async {}, skip: ![!Platform.isAndroid!]);
  patrolTest('c', ($) async {}, skip: [!defaultTargetPlatform == TargetPlatform.iOS!]);
  if ([!kIsWeb!] || [!defaultTargetPlatform != TargetPlatform.macOS!]) {
    group('g', () {
      patrolTest('d', ($) async {});
    });
  }
}
''',
    r'''
// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('a', ($) async {}, skip: patrolTargetPlatform == PatrolTargetPlatform.android);
  patrolTest('b', ($) async {}, skip: !(patrolTargetPlatform == PatrolTargetPlatform.android));
  patrolTest('c', ($) async {}, skip: patrolTargetPlatform == PatrolTargetPlatform.iOS);
  if (patrolTargetPlatform == PatrolTargetPlatform.web || patrolTargetPlatform != PatrolTargetPlatform.macOS) {
    group('g', () {
      patrolTest('d', ($) async {});
    });
  }
}
''',
  );

  Future<void> test_no_fix_without_patrol_value() => assertNoFix(r'''
import 'package:flutter/foundation.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('a', ($) async {}, skip: [!defaultTargetPlatform == TargetPlatform.linux!]);
}
''');

  Future<void> test_outside_registration_ignored() => assertNoDiagnostics(r'''
// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('a', ($) async {
    if (Platform.isAndroid) {
      await $(#a).tap();
    }
  });
  if (kIsWeb) {
    print('web');
  }
  testWidgets('b', (tester) async {}, skip: kIsWeb);
}
''');
}

@reflectiveTest
class PreferCrossPlatformSelectorTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferCrossPlatformSelector();
    super.setUp();
    registerFix(
      PreferCrossPlatformSelector.code,
      PreferCrossPlatformSelectorFix.new,
    );
  }

  Future<void> test_same_text() => assertFixed(
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    const allow = 'Allow';
    await $.platform.mobile.tap([!MobileSelector(android: AndroidSelector(text: allow), ios: IOSSelector(label: allow))!]);
    await $.platform.mobile.tap([!MobileSelector(ios: const IOSSelector(text: 'OK'), android: const AndroidSelector(text: 'OK'))!]);
  });
}
''',
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    const allow = 'Allow';
    await $.platform.mobile.tap(Selector(text: allow));
    await $.platform.mobile.tap(Selector(text: 'OK'));
  });
}
''',
  );

  Future<void> test_different_selectors_ignored() => assertNoDiagnostics(r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $.platform.mobile.tap(MobileSelector(android: AndroidSelector(text: 'Allow'), ios: IOSSelector(label: 'Zezwól')));
    await $.platform.mobile.tap(MobileSelector(android: AndroidSelector(text: 'Allow'), ios: IOSSelector(identifier: 'Allow')));
    await $.platform.mobile.tap(MobileSelector(android: AndroidSelector(text: 'Allow')));
  });
}
''');
}
