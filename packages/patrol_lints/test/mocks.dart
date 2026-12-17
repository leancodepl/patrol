import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:path/path.dart' as p;

/// Minimal mocks of the APIs the rules look at.
mixin MockPatrol on AnalysisRuleTest {
  @override
  bool get addFlutterPackageDep => true;

  @override
  void setUp() {
    newPackage('flutter_test').addFile('lib/flutter_test.dart', '''
import 'package:flutter/widgets.dart';

class Finder {}

class CommonFinders {
  const CommonFinders();
  Finder byKey(Key key, {bool skipOffstage = true}) => Finder();
  Finder text(String text, {bool findRichText = false, bool skipOffstage = true}) => Finder();
  Finder textContaining(Pattern pattern, {bool findRichText = false, bool skipOffstage = true}) => Finder();
  Finder byType(Type type, {bool skipOffstage = true}) => Finder();
  Finder byIcon(IconData icon, {bool skipOffstage = true}) => Finder();
  Finder byWidget(Widget widget, {bool skipOffstage = true}) => Finder();
  Finder descendant({required Finder of, required Finder matching, bool matchRoot = false, bool skipOffstage = true}) => Finder();
}

const find = CommonFinders();

class WidgetTester {
  Future<void> tap(Finder finder, {bool warnIfMissed = true}) async {}
  Future<void> longPress(Finder finder) async {}
  Future<void> enterText(Finder finder, String text) async {}
  Future<void> pump([Duration? duration]) async {}
  Future<int> pumpAndSettle([Duration duration = const Duration(milliseconds: 100)]) async => 0;
  Future<void> pumpWidget(Widget widget, {Duration? duration}) async {}
  Future<T?> runAsync<T>(Future<T> Function() callback) async => null;
}

class TestWidgetsFlutterBinding {
  static TestWidgetsFlutterBinding ensureInitialized() => TestWidgetsFlutterBinding();
}

void testWidgets(
  String description,
  Future<void> Function(WidgetTester) callback, {
  bool? skip,
  Object? variant,
  dynamic tags,
  int? retry,
}) {}

void group(String description, void Function() body, {dynamic tags}) {}

void setUp(dynamic Function() body) {}

void tearDown(dynamic Function() body) {}

void expect(dynamic actual, dynamic matcher) {}

Future<void> expectLater(dynamic actual, dynamic matcher) async {}

const Object findsOneWidget = Object();

Object matchesGoldenFile(Object key) => Object();
''');

    newPackage('integration_test').addFile('lib/integration_test.dart', '''
class IntegrationTestWidgetsFlutterBinding {
  static IntegrationTestWidgetsFlutterBinding ensureInitialized() =>
      IntegrationTestWidgetsFlutterBinding();
}
''');

    newPackage('patrol_finders').addFile('lib/patrol_finders.dart', r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class PatrolFinder implements Finder {
  PatrolFinder $(dynamic matching) => this;
  PatrolFinder containing(dynamic matching) => this;
  Future<void> tap({Duration? visibleTimeout}) async {}
  Future<void> longPress() async {}
  Future<void> enterText(String text, {Duration? visibleTimeout}) async {}
  Future<PatrolFinder> scrollTo({Finder? view}) async => this;
  Future<PatrolFinder> waitUntilVisible({Duration? timeout}) async => this;
  Future<PatrolFinder> waitUntilExists({Duration? timeout}) async => this;
}

class PatrolTesterConfig {
  const PatrolTesterConfig({this.printLogs = false, this.settleTimeout});
  final bool printLogs;
  final Duration? settleTimeout;
}

extension ActionCombiner on Future<PatrolFinder> {
  Future<void> tap({Duration? visibleTimeout}) async {}
  Future<void> enterText(String text, {Duration? visibleTimeout}) async {}
}

class PatrolTester {
  PatrolTester({required WidgetTester tester, PatrolTesterConfig config = const PatrolTesterConfig()});
  WidgetTester get tester => WidgetTester();
  Future<PatrolFinder> scrollUntilVisible({required Finder finder, Finder? view}) async => PatrolFinder();
  PatrolFinder call(dynamic matching) => PatrolFinder();
  Future<void> pump([Duration? duration]) async {}
  Future<void> pumpAndSettle() async {}
  Future<void> pumpWidget(Widget widget) async {}
  Future<void> pumpWidgetAndSettle(Widget widget) async {}
}

void patrolWidgetTest(
  String description,
  Future<void> Function(PatrolTester $) callback, {
  dynamic tags,
  PatrolTesterConfig config = const PatrolTesterConfig(),
}) {}
''');

    newPackage('patrol').addFile('lib/patrol.dart', r'''
import 'package:patrol_finders/patrol_finders.dart';

export 'package:patrol_finders/patrol_finders.dart';

void patrolSetUp(dynamic Function() body) {}

void patrolTearDown(dynamic Function() body) {}

class PatrolIntegrationTester extends PatrolTester {
  PatrolIntegrationTester() : super(tester: WidgetTester());
  PlatformAutomator get platform => PlatformAutomator();
}

abstract interface class CompoundSelector {}

enum PatrolTargetPlatform { android, iOS, macOS, web }

PatrolTargetPlatform get patrolTargetPlatform => PatrolTargetPlatform.android;

class MobileSelector implements CompoundSelector {
  MobileSelector({IOSSelector? ios, AndroidSelector? android});
}

class Selector implements CompoundSelector {
  Selector({this.text, this.resourceId});
  String? text;
  String? resourceId;
}

class IOSSelector implements CompoundSelector {
  const IOSSelector({this.text, this.label, this.identifier});
  final String? text;
  final String? label;
  final String? identifier;
}

class AndroidSelector implements CompoundSelector {
  const AndroidSelector({this.text});
  final String? text;
}

class MobileAutomator {
  Future<void> tap(CompoundSelector selector, {Duration? timeout}) async {}
  Future<void> grantPermissionWhenInUse() async {}
  Future<void> grantPermissionOnlyThisTime() async {}
  Future<void> denyPermission() async {}
}

class IOSAutomator {
  Future<void> tap(IOSSelector selector, {String? appId, Duration? timeout}) async {}
}

class AndroidAutomator {
  Future<void> tap(AndroidSelector selector, {Duration? timeout}) async {}
}

class PlatformAutomator {
  final mobile = MobileAutomator();
  final ios = IOSAutomator();
  final android = AndroidAutomator();
  Future<void> tap(Selector selector, {String? appId, Duration? timeout}) async {}
}

void patrolTest(
  String description,
  Future<void> Function(PatrolIntegrationTester $) callback, {
  bool? skip,
  Object? variant,
  dynamic tags,
  PatrolTesterConfig config = const PatrolTesterConfig(printLogs: true),
}) {}
''');
    super.setUp();

    final flutterRoot = addFlutter().parent.path;
    final framework = getFile(
      p.join(flutterRoot, 'lib', 'src', 'widgets', 'framework.dart'),
    );
    framework.writeAsStringSync('''
${framework.readAsStringSync()}

void runApp(Widget app) {}

class ListView {}

class Scrollable {}

class WidgetsFlutterBinding {
  static WidgetsFlutterBinding ensureInitialized() => WidgetsFlutterBinding();
}
''');
    final constants = getFile(
      p.join(flutterRoot, 'lib', 'src', 'foundation', 'constants.dart'),
    );
    constants.writeAsStringSync('''
${constants.readAsStringSync()}

const bool kIsWeb = false;

enum TargetPlatform { android, fuchsia, iOS, linux, macOS, windows }

TargetPlatform get defaultTargetPlatform => TargetPlatform.android;
''');
    final assertions = getFile(
      p.join(flutterRoot, 'lib', 'src', 'foundation', 'assertions.dart'),
    );
    assertions.writeAsStringSync(
      assertions.readAsStringSync().replaceFirst(
        'static void reportError(FlutterErrorDetails details) {}',
        'static void reportError(FlutterErrorDetails details) {}\n'
            '  static void Function(FlutterErrorDetails)? onError;',
      ),
    );
  }
}
