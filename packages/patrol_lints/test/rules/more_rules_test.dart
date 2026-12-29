import 'package:patrol_lints/src/rules/await_patrol_actions.dart';
import 'package:patrol_lints/src/rules/patrol_test_names.dart';
import 'package:patrol_lints/src/rules/patrol_tester_config_print_logs.dart';
import 'package:patrol_lints/src/rules/patrol_tester_named_dollar.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_set_up.dart';
import 'package:patrol_lints/src/rules/prefer_patrol_widget_test.dart';
import 'package:patrol_lints/src/rules/scroll_view_needs_scrollable.dart';
import 'package:patrol_lints/src/rules/unique_test_keys.dart';
import 'package:patrol_lints/src/rules/valid_patrol_tags.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import '../support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(PreferPatrolSetUpTest);
    defineReflectiveTests(AwaitPatrolActionsTest);
    defineReflectiveTests(PatrolTesterConfigPrintLogsTest);
    defineReflectiveTests(ScrollViewNeedsScrollableTest);
    defineReflectiveTests(ValidPatrolTagsTest);
    defineReflectiveTests(UniqueTestKeysTest);
    defineReflectiveTests(PatrolTesterNamedDollarTest);
    defineReflectiveTests(PreferPatrolWidgetTestTest);
    defineReflectiveTests(UniqueGroupNamesTest);
    defineReflectiveTests(PatrolTestNameTooLongTest);
  });
}

@reflectiveTest
class PreferPatrolSetUpTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolSetUp();
    super.setUp();
    registerFix(PreferPatrolSetUp.code, PreferPatrolSetUpFix.new);
  }

  Future<void> test_replaced() => assertFixed(
    r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  [!setUp!](() {});
  [!tearDown!](() {});
  patrolTest('t', ($) async {});
}
''',
    r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolSetUp(() {});
  patrolTearDown(() {});
  patrolTest('t', ($) async {});
}
''',
  );

  Future<void> test_widget_tests_ignored() => assertNoDiagnostics('''
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {});
}
''');
}

@reflectiveTest
class AwaitPatrolActionsTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = AwaitPatrolActions();
    super.setUp();
    registerFix(AwaitPatrolActions.code, AwaitPatrolActionsFix.new);
  }

  Future<void> test_awaited() => assertFixed(
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    [!$(#login).tap()!];
    [!$(#list).scrollTo().tap()!];
    [!$.pumpAndSettle()!];
    await $(#ok).tap();
    final future = $(#later).tap();
    await future;
  });
}
''',
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $(#login).tap();
    await $(#list).scrollTo().tap();
    await $.pumpAndSettle();
    await $(#ok).tap();
    final future = $(#later).tap();
    await future;
  });
}
''',
  );

  Future<void> test_no_fix_outside_async() => assertNoFix(r'''
import 'package:patrol/patrol.dart';

void helper(PatrolIntegrationTester $) {
  [!$(#login).tap()!];
}
''');
}

@reflectiveTest
class PatrolTesterConfigPrintLogsTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PatrolTesterConfigPrintLogs();
    super.setUp();
    registerFix(
      PatrolTesterConfigPrintLogs.code,
      PatrolTesterConfigPrintLogsFix.new,
    );
  }

  Future<void> test_added() => assertFixed(
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('a', ($) async {}, config: [!PatrolTesterConfig()!]);
  patrolTest('b', ($) async {}, config: [!const PatrolTesterConfig(settleTimeout: Duration.zero)!]);
  patrolTest('c', ($) async {}, config: const PatrolTesterConfig(printLogs: false));
  patrolWidgetTest('d', ($) async {}, config: const PatrolTesterConfig());
}
''',
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('a', ($) async {}, config: PatrolTesterConfig(printLogs: true));
  patrolTest('b', ($) async {}, config: const PatrolTesterConfig(printLogs: true, settleTimeout: Duration.zero));
  patrolTest('c', ($) async {}, config: const PatrolTesterConfig(printLogs: false));
  patrolWidgetTest('d', ($) async {}, config: const PatrolTesterConfig());
}
''',
  );
}

@reflectiveTest
class ScrollViewNeedsScrollableTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = ScrollViewNeedsScrollable();
    super.setUp();
    registerFix(
      ScrollViewNeedsScrollable.code,
      ScrollViewNeedsScrollableFix.new,
    );
  }

  Future<void> test_appended() => assertFixed(
    r'''
import 'package:flutter/widgets.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $(#item).scrollTo(view: [!$(ListView)!]);
    await $(#item).scrollTo(view: [!$(#page).$(ListView)!]);
    await $.scrollUntilVisible(finder: $(#item), view: [!$(ListView)!]);
    await $(#item).scrollTo(view: $(ListView).$(Scrollable));
    await $(#item).scrollTo(view: $(#list));
  });
}
''',
    r'''
import 'package:flutter/widgets.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('t', ($) async {
    await $(#item).scrollTo(view: $(ListView).$(Scrollable));
    await $(#item).scrollTo(view: $(#page).$(ListView).$(Scrollable));
    await $.scrollUntilVisible(finder: $(#item), view: $(ListView).$(Scrollable));
    await $(#item).scrollTo(view: $(ListView).$(Scrollable));
    await $(#item).scrollTo(view: $(#list));
  });
}
''',
  );
}

@reflectiveTest
class ValidPatrolTagsTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = ValidPatrolTags();
    super.setUp();
  }

  Future<void> test_flagged() => assertMarked(r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  group('g', () {
    patrolTest('a', ($) async {}, tags: ['smoke', 'physical-device', [!'smoke test'!], [!'1st'!]]);
  }, tags: [!'-x'!]);
  patrolTest('b', ($) async {}, tags: 'android');
}
''');
}

@reflectiveTest
class UniqueTestKeysTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = UniqueTestKeys();
    super.setUp();
  }

  Future<void> test_flagged() => assertMarked('''
import 'package:flutter/widgets.dart';

class Keys {
  static const login = Key('login');
  static const email = ValueKey('email');
  static const [!signIn!] = Key('login');
  static const [!mail!] = Key('email');
  static const count = ValueKey(1);
  static const otherCount = ValueKey(1);
}
''');
}

@reflectiveTest
class PatrolTesterNamedDollarTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PatrolTesterNamedDollar();
    super.setUp();
    registerFix(PatrolTesterNamedDollar.code, PatrolTesterNamedDollarFix.new);
  }

  Future<void> test_renamed() => assertFixed(
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('a', ([!tester!]) async {
    await tester(#login).tap();
  });
  patrolTest('b', ([!PatrolIntegrationTester p!]) async {
    await p.pumpAndSettle();
  });
  patrolTest('c', ($) async {});
  patrolWidgetTest('d', (_) async {});
}
''',
    r'''
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('a', ($) async {
    await $(#login).tap();
  });
  patrolTest('b', (PatrolIntegrationTester $) async {
    await $.pumpAndSettle();
  });
  patrolTest('c', ($) async {});
  patrolWidgetTest('d', (_) async {});
}
''',
  );
}

@reflectiveTest
class PreferPatrolWidgetTestTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolWidgetTest();
    super.setUp();
    registerFix(PreferPatrolWidgetTest.code, PreferPatrolWidgetTestFix.new);
  }

  Future<void> test_replaced() => assertFixed(
    '''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

void main() {
  [!testWidgets!]('t', (tester) async {
    final patrol = PatrolTester(
      tester: tester,
      config: const PatrolTesterConfig(printLogs: true),
    );
    await tester.pumpWidget(const Text('a'));
    await patrol(#a).tap();
  }, tags: ['x']);
}
''',
    r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/patrol_finders.dart';

void main() {
  patrolWidgetTest('t', ($) async {
    await $.tester.pumpWidget(const Text('a'));
    await $(#a).tap();
  }, tags: ['x'], config: const PatrolTesterConfig(printLogs: true));
}
''',
  );

  Future<void> test_plain_test_widgets_ignored() => assertNoDiagnostics('''
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('t', (tester) async {});
}
''');
}

@reflectiveTest
class UniqueGroupNamesTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = UniquePatrolTestNames();
    super.setUp();
  }

  Future<void> test_flagged() => assertMarked(r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  group('login', () {});
  group([!'login'!], () {});
  patrolTest('login', ($) async {});
}
''');
}

@reflectiveTest
class PatrolTestNameTooLongTest extends PatrolRuleTest {
  @override
  String get testFilePath =>
      '$testPackageRootPath/patrol_test/features/login_test.dart';

  @override
  void setUp() {
    rule = PatrolTestNameTooLong();
    super.setUp();
  }

  // 'features.login_test' (19) + ' ' + group (100) + ' ' + test (70) = 191.
  Future<void> test_flagged() => assertMarked('''
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  group('${'g' * 100}', () {
    patrolTest([!'${'t' * 70}'!], (\$) async {});
    patrolTest('${'t' * 69}', (\$) async {});
  });
}
''');
}
