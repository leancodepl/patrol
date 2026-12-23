// Regression tests for quick fixes that produced invalid code or changed what
// a test does, found in review.
import 'package:patrol_lints/src/rules/avoid_binding_init_in_patrol_tests.dart';
import 'package:patrol_lints/src/rules/avoid_redundant_waits.dart';
import 'package:patrol_lints/src/rules/avoid_test_widgets_in_patrol_tests.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_actions.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_finder_shorthand.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_finders.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_set_up.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_widget_test.dart';
import 'package:patrol_lints/src/rules/scroll_view_needs_scrollable.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import '../support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(BindingInitInUnbracedIfTest);
    defineReflectiveTests(RedundantWaitWithOwnTimeoutTest);
    defineReflectiveTests(PrefixedTestWidgetsTest);
    defineReflectiveTests(CompoundFinderActionTest);
    defineReflectiveTests(CompoundFinderShorthandTest);
    defineReflectiveTests(CompoundDescendantTest);
    defineReflectiveTests(ShadowedDollarTest);
    defineReflectiveTests(PrefixedPatrolSetUpTest);
    defineReflectiveTests(PrefixedPatrolWidgetTestTest);
    defineReflectiveTests(ConfigWithLocalsTest);
    defineReflectiveTests(PrefixedScrollableTest);
  });
}

@reflectiveTest
class BindingInitInUnbracedIfTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = AvoidBindingInitInPatrolTests();
    super.setUp();
    registerFix(
      AvoidBindingInitInPatrolTests.code,
      AvoidBindingInitInPatrolTestsFix.new,
    );
  }

  Future<void> test_body_kept() => assertFixed(
    r'''
import 'package:flutter/widgets.dart';
import 'package:patrol/patrol.dart';

var ready = false;

void main() {
  if (ready) [!WidgetsFlutterBinding.ensureInitialized()!];
  patrolTest('t', ($) async {});
}
''',
    r'''
import 'package:flutter/widgets.dart';
import 'package:patrol/patrol.dart';

var ready = false;

void main() {
  if (ready) {}
  patrolTest('t', ($) async {});
}
''',
  );
}

@reflectiveTest
class RedundantWaitWithOwnTimeoutTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = AvoidRedundantWaits();
    super.setUp();
  }

  Future<void> test_ignored() => assertNoDiagnostics(r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $(#a).waitUntilVisible();
    await $(#a).tap(visibleTimeout: Duration.zero);
  });
}
''');
}

@reflectiveTest
class PrefixedTestWidgetsTest extends PatrolRuleTest {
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

  Future<void> test_prefix_replaced() => assertFixed(
    '''
// ignore_for_file: unused_import
import 'package:flutter_test/flutter_test.dart' as ft;
import 'package:patrol/patrol.dart';

void main() {
  ft.[!testWidgets!]('t', (tester) async {
    await tester.pump();
  });
}
''',
    r'''
// ignore_for_file: unused_import
import 'package:flutter_test/flutter_test.dart' as ft;
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $.tester.pump();
  });
}
''',
  );
}

@reflectiveTest
class CompoundFinderActionTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolActions();
    super.setUp();
    registerFix(PreferPatrolActions.code, PreferPatrolActionsFix.new);
  }

  Future<void> test_parenthesized() => assertFixed(
    r'''
import 'package:patrol/patrol.dart';

var choose = false;

void main() {
  patrolTest('t', ($) async {
    await [!$.tester.tap(choose ? $(#a) : $(#b))!];
  });
}
''',
    r'''
import 'package:patrol/patrol.dart';

var choose = false;

void main() {
  patrolTest('t', ($) async {
    await (choose ? $(#a) : $(#b)).tap();
  });
}
''',
  );
}

@reflectiveTest
class CompoundFinderShorthandTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolFinderShorthand();
    super.setUp();
    registerFix(
      PreferPatrolFinderShorthand.code,
      PreferPatrolFinderShorthandFix.new,
    );
  }

  Future<void> test_parenthesized() => assertFixed(
    r'''
import 'package:patrol/patrol.dart';

var choose = false;

void main() {
  patrolTest('t', ($) async {
    await $([!choose ? $(#a) : $(#b)!]).tap();
  });
}
''',
    r'''
import 'package:patrol/patrol.dart';

var choose = false;

void main() {
  patrolTest('t', ($) async {
    await (choose ? $(#a) : $(#b)).tap();
  });
}
''',
  );
}

@reflectiveTest
class CompoundDescendantTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolFinders();
    super.setUp();
    registerFix(PreferPatrolFinders.code, PreferPatrolFindersFix.new);
  }

  Future<void> test_parenthesized() => assertFixed(
    r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

var choose = false;

void main() {
  patrolTest('t', ($) async {
    const key = Key('k');
    expect([!find.descendant(of: choose ? $(#a) : $(#b), matching: find.byKey(key))!], findsOneWidget);
  });
}
''',
    r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

var choose = false;

void main() {
  patrolTest('t', ($) async {
    const key = Key('k');
    expect((choose ? $(#a) : $(#b)).$(key), findsOneWidget);
  });
}
''',
  );
}

@reflectiveTest
class ShadowedDollarTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolFinders();
    super.setUp();
  }

  Future<void> test_ignored() => assertNoDiagnostics(r'''
// ignore_for_file: unused_local_variable, unused_catch_clause
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

class LoginModule {
  LoginModule(this.$);

  final PatrolTester $;

  static void check() => expect(find.text('a'), findsOneWidget);
}

void main() {
  patrolTest('t', ($) async {
    {
      final $ = 0;
      expect(find.text('b'), findsOneWidget);
    }
    for (final $ in [1]) {
      expect(find.text('c'), findsOneWidget);
    }
    try {} catch ($) {
      expect(find.text('d'), findsOneWidget);
    }
  });
}
''');
}

@reflectiveTest
class PrefixedPatrolSetUpTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolSetUp();
    super.setUp();
    registerFix(PreferPatrolSetUp.code, PreferPatrolSetUpFix.new);
  }

  Future<void> test_prefix_kept() => assertFixed(
    r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart' as p;

void main() {
  [!setUp!](() {});
  p.patrolTest('t', ($) async {});
}
''',
    r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart' as p;

void main() {
  p.patrolSetUp(() {});
  p.patrolTest('t', ($) async {});
}
''',
  );
}

@reflectiveTest
class PrefixedPatrolWidgetTestTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolWidgetTest();
    super.setUp();
    registerFix(PreferPatrolWidgetTest.code, PreferPatrolWidgetTestFix.new);
  }

  Future<void> test_prefix_replaced() => assertFixed(
    r'''
import 'package:flutter_test/flutter_test.dart' as ft;
import 'package:patrol_finders/patrol_finders.dart';

void main() {
  ft.[!testWidgets!]('t', (tester) async {
    final $ = PatrolTester(tester: tester);
    await $.pump();
  });
}
''',
    r'''
import 'package:flutter_test/flutter_test.dart' as ft;
import 'package:patrol_finders/patrol_finders.dart';

void main() {
  patrolWidgetTest('t', ($) async {
    await $.pump();
  });
}
''',
  );
}

@reflectiveTest
class ConfigWithLocalsTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolWidgetTest();
    super.setUp();
    registerFix(PreferPatrolWidgetTest.code, PreferPatrolWidgetTestFix.new);
  }

  Future<void> test_no_fix() => assertNoFix(r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

void main() {
  [!testWidgets!]('t', (tester) async {
    const config = PatrolTesterConfig(printLogs: true);
    final $ = PatrolTester(tester: tester, config: config);
    await $.pump();
  });
}
''');
}

@reflectiveTest
class PrefixedScrollableTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = ScrollViewNeedsScrollable();
    super.setUp();
    registerFix(
      ScrollViewNeedsScrollable.code,
      ScrollViewNeedsScrollableFix.new,
    );
  }

  Future<void> test_prefix_kept() => assertFixed(
    r'''
import 'package:flutter/widgets.dart' as widgets;
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $(#a).scrollTo(view: [!$(widgets.ListView)!]);
  });
}
''',
    r'''
import 'package:flutter/widgets.dart' as widgets;
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $(#a).scrollTo(view: $(widgets.ListView).$(widgets.Scrollable));
  });
}
''',
  );
}
