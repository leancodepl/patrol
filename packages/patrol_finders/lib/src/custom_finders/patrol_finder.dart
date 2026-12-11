import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meta/meta.dart';
import 'package:patrol_finders/patrol_finders.dart';
import 'package:patrol_finders/src/custom_finders/utils.dart';
import 'package:patrol_log/patrol_log.dart';

/// Thrown when some [PatrolFinder]'s method fails.
class PatrolFinderException implements Exception {
  /// Creates a new [PatrolFinderException].
  const PatrolFinderException(this.message);

  /// Cause of the exception.
  final String message;

  @override
  String toString() => message;
}

/// Creates a [Finder] from [matching].
///
/// This function maps types onto Flutter finders.
///
/// ### Usage
///
/// Usually, you won't use this function directly. Instead, you'll use
/// [PatrolTester.call] and [PatrolFinder.$], like this:
///
/// ```dart
/// patrolTest(
///    'increase counter text',
///    ($) async {
///      // calls createFinder method under the hood
///      await $(Scaffold).$(#passwordTextField).enterText('my password');
///    },
/// );
/// ```
///
/// ### What does this method accept?
///
/// The [Finder] that this method returns depends on the type of [matching].
/// Supported types of [matching] are:
/// - [Type], which translates to [CommonFinders.byType], for example:
///   ```dart
///   final finder = createFinder(Button);
///   ```
/// - [Key], which translates to [CommonFinders.byKey], for example:
///   ```dart
///   final finder = createFinder(Key('signInWithGoogle'));
///   ```
/// - [Symbol], which translates to [CommonFinders.byKey], for example:
///   ```dart
///   final finder = createFinder(#signInWithGoogle);
///   ```
/// - [String], which translates to [CommonFinders.text], for example:
///   ```dart
///   final finder = createFinder('Sign in with Google');
///   ```
/// - [Pattern], which translates to [CommonFinders.textContaining]. Example
///   [Pattern] is a [RegExp].
///   ```dart
///   final finder = createFinder(RegExp('.*in with.*'));
///   ```
/// - [IconData], which translates to [CommonFinders.byIcon], for example:
///   ```dart
///   final finder = createFinder(Icons.add);
///   ```
/// - [PatrolFinder], which returns a [Finder] that the [PatrolFinder] resolves
///   to, for example:
///   ```dart
///   final finder = createFinder($(Text('Sign in with Google')));
///   ```
/// - [Finder], which simply returns the [Finder] itself.
///   ```dart
///   final finder = createFinder(find.text('Log in'));
///   ```
/// - [Widget], which translates to [CommonFinders.byWidget], for example:
///   ```dart
///   final finder = createFinder(Text('some text'));
///   ```
///
/// See also:
///  - [PatrolTester.call]
///  - [PatrolFinder.$]
/// -  [PatrolFinder.resolve]
@visibleForTesting
Finder createFinder(dynamic matching) {
  if (matching is Type) {
    return find.byType(matching);
  }

  if (matching is Key) {
    return find.byKey(matching);
  }

  if (matching is Symbol) {
    return find.byKey(Key(matching.name));
  }

  if (matching is String) {
    return find.text(matching, findRichText: true);
  }

  if (matching is Pattern) {
    return find.textContaining(matching, findRichText: true);
  }

  if (matching is IconData) {
    return find.byIcon(matching);
  }

  if (matching is PatrolFinder) {
    return matching.finder;
  }

  if (matching is Finder) {
    return matching;
  }

  if (matching is Widget) {
    return find.byWidget(matching);
  }

  throw ArgumentError(
    'Argument of type ${matching.runtimeType} is not supported. '
    'Supported types: Type, Key, Symbol, String, Pattern, IconData, '
    'PatrolFinder, Finder, Widget',
  );
}

/// Patrol custom finder, also known as `$`.
///
/// This is decorator around [Finder] that extends it with Patrol features, but
/// also preserves Finder's behavior.
class PatrolFinder extends MatchFinder {
  /// Creates a new [PatrolFinder] with the given [finder] and [tester].
  ///
  /// Usually, you won't use this constructor directly. Instead, you'll use the
  /// [PatrolTester] (which is provided by [PatrolWidgetTestCallback] in
  /// [patrolWidgetTest]) and [PatrolFinder.$].
  @internal
  PatrolFinder({required this.finder, required this.tester});

  /// Returns a [PatrolFinder] that looks for [matching] in descendants of
  /// [parentFinder]. If [parentFinder] is null, it looks for [matching]
  /// anywhere in the widget tree.
  @internal
  factory PatrolFinder.resolve({
    required dynamic matching,
    required Finder? parentFinder,
    required PatrolTester tester,
  }) {
    final finder = createFinder(matching);

    if (parentFinder != null) {
      return PatrolFinder(
        tester: tester,
        finder: find.descendant(of: parentFinder, matching: finder),
      );
    }

    return PatrolFinder(tester: tester, finder: finder);
  }

  /// Finder that this [PatrolFinder] wraps.
  final Finder finder;

  /// [PatrolTester] that this [PatrolFinder] wraps.
  final PatrolTester tester;

  /// Wraps a function with a log entry for the start and end of the function.
  ///
  /// If [description] is provided, it replaces the auto-generated step text in
  /// the patrol log. On failure, the error is wrapped in [PatrolStepException]
  /// with that description (e.g. `failed on: …`).
  Future<T> wrapWithPatrolLog<T>({
    required String action,
    String? value,
    String? description,
    required String color,
    required Future<T> Function() function,
    bool enablePatrolLog = true,
  }) async {
    final shouldLog = tester.config.printLogs && enablePatrolLog;
    if (!shouldLog && description == null) {
      return function();
    }

    final text =
        description ??
        _defaultStepText(action: action, value: value, color: color);
    if (shouldLog) {
      tester.patrolLog.log(
        StepEntry(action: text, status: StepEntryStatus.start),
      );
    }
    try {
      final result = await function();
      if (shouldLog) {
        tester.patrolLog.log(
          StepEntry(action: text, status: StepEntryStatus.success),
        );
      }
      return result;
    } catch (err, st) {
      if (shouldLog) {
        tester.patrolLog.log(
          StepEntry(action: text, status: StepEntryStatus.failure),
        );
      }
      if (description != null) {
        Error.throwWithStackTrace(
          PatrolStepException(description: description, cause: err),
          st,
        );
      }
      rethrow;
    }
  }

  String _defaultStepText({
    required String action,
    String? value,
    required String color,
  }) {
    final finderText = finder
        .toString(describeSelf: true)
        .replaceAll('A finder that searches for', '')
        .replaceAll(' (considering only hit-testable ones)', '')
        .replaceAll(' (ignoring all but first)', '');

    final valueText = value != null ? ' "$value"' : '';
    return '$color$action${AnsiCodes.reset}$valueText$finderText';
  }

  /// Waits until this finder finds at least 1 visible widget and then taps on
  /// it.
  ///
  /// Example:
  /// ```dart
  /// // taps on the first widget having Key('createAccount')
  /// await $(#createAccount).tap();
  /// ```
  ///
  /// If the finder finds more than 1 widget, you can choose which one to tap
  /// on:
  ///
  /// ```dart
  /// // taps on the third TextButton widget
  /// await $(TextButton).at(2).tap();
  /// ```
  ///
  /// This method automatically calls [WidgetTester.pumpAndSettle] after
  /// tapping. If you want to disable this behavior, set [settlePolicy] to
  /// [SettlePolicy.noSettle].
  ///
  /// See also:
  ///  - [PatrolFinder.waitUntilVisible], which is used to wait for the widget
  ///    to appear
  ///  - [WidgetController.tap]
  ///
  /// If [description] is provided, it replaces the auto-generated step text in
  /// the patrol log and is included in the error message on failure.
  Future<void> tap({
    SettlePolicy? settlePolicy,
    Duration? visibleTimeout,
    Duration? settleTimeout,
    Alignment alignment = Alignment.center,
    String? description,
  }) => wrapWithPatrolLog(
    action: 'tap',
    color: AnsiCodes.yellow,
    description: description,
    function: () => tester.tap(
      this,
      settlePolicy: settlePolicy,
      visibleTimeout: visibleTimeout,
      settleTimeout: settleTimeout,
      alignment: alignment,
      enablePatrolLog: false,
    ),
  );

  /// Waits until this finder finds at least 1 visible widget and then makes
  /// long press gesture on it.
  ///
  /// Example:
  /// ```dart
  /// // long presses on the first widget having Key('createAccount')
  /// await $(#createAccount).longPress();
  /// ```
  ///
  /// If the finder finds more than 1 widget, you can choose which one to make
  /// long press on:
  ///
  /// ```dart
  /// // long presses on the third TextButton widget
  /// await $(TextButton).at(2).longPress();
  /// ```
  ///
  /// After long press gesture this method automatically calls
  /// [WidgetTester.pumpAndSettle]. If you want to disable this behavior,
  /// set [settlePolicy] to [SettlePolicy.noSettle].
  ///
  /// See also:
  ///  - [PatrolFinder.waitUntilVisible], which is used to wait for the widget
  ///    to appear
  ///  - [WidgetController.longPress]
  ///
  /// If [description] is provided, it replaces the auto-generated step text in
  /// the patrol log and is included in the error message on failure.
  Future<void> longPress({
    SettlePolicy? settlePolicy,
    Duration? visibleTimeout,
    Duration? settleTimeout,
    Alignment alignment = Alignment.center,
    String? description,
  }) => wrapWithPatrolLog(
    action: 'longPress',
    color: AnsiCodes.yellow,
    description: description,
    function: () => tester.longPress(
      this,
      settlePolicy: settlePolicy,
      visibleTimeout: visibleTimeout,
      settleTimeout: settleTimeout,
      alignment: alignment,
      enablePatrolLog: false,
    ),
  );

  /// Waits until this finder finds at least 1 visible widget and then enters
  /// text into it.
  ///
  /// Example:
  /// ```dart
  /// // enters text into the first widget having Key('email')
  /// await $(#email).enterText('user@example.com');
  /// ```
  ///
  /// If the finder finds more than 1 widget, you can choose which one to enter
  /// text into:
  ///
  /// ```dart
  /// // enters text into the third TextField widget
  /// await $(TextField).at(2).enterText('Code ought to be lean');
  /// ```
  ///
  /// This method automatically calls [WidgetTester.pumpAndSettle] after
  /// entering text. If you want to disable this behavior, set [settlePolicy] to
  /// [SettlePolicy.noSettle].
  ///
  /// See also:
  ///  - [PatrolFinder.waitUntilVisible], which is used to wait for the widget
  ///    to appear
  ///  - [WidgetTester.enterText]
  ///
  /// If [description] is provided, it replaces the auto-generated step text in
  /// the patrol log and is included in the error message on failure.
  Future<void> enterText(
    String text, {
    SettlePolicy? settlePolicy,
    Duration? visibleTimeout,
    Duration? settleTimeout,
    Alignment alignment = Alignment.center,
    bool hideKeyboard = true,
    String? description,
  }) => wrapWithPatrolLog(
    action: 'enterText',
    color: AnsiCodes.magenta,
    description: description,
    function: () => tester.enterText(
      this,
      text,
      settlePolicy: settlePolicy,
      visibleTimeout: visibleTimeout,
      settleTimeout: settleTimeout,
      alignment: alignment,
      enablePatrolLog: false,
      hideKeyboard: hideKeyboard,
    ),
  );

  /// Shorthand for [PatrolTester.scrollUntilVisible].
  ///
  /// Scrolls [view] in [scrollDirection] until this finder finds
  /// at least one visible widget.
  ///
  /// It also ensures that [view] is visible, by calling
  /// [PatrolFinder.waitUntilVisible].
  ///
  /// See also:
  ///  - [PatrolTester.scrollUntilVisible], which this method wraps
  ///
  /// If [description] is provided, it replaces the auto-generated step text in
  /// the patrol log and is included in the error message on failure.
  Future<PatrolFinder> scrollTo({
    Finder? view,
    double step = defaultScrollDelta,
    AxisDirection? scrollDirection,
    int maxScrolls = defaultScrollMaxIteration,
    Duration? settleBetweenScrollsTimeout,
    Duration? dragDuration,
    SettlePolicy? settlePolicy,
    bool? dragWithoutFling,
    Alignment alignment = Alignment.center,
    String? description,
  }) {
    return wrapWithPatrolLog(
      action: 'scrollTo',
      color: AnsiCodes.green,
      description: description,
      function: () {
        return tester.scrollUntilVisible(
          finder: this,
          view: view,
          delta: step,
          scrollDirection: scrollDirection,
          maxScrolls: maxScrolls,
          settleBetweenScrollsTimeout: settleBetweenScrollsTimeout,
          settlePolicy: settlePolicy,
          dragWithoutFling: dragWithoutFling,
          dragDuration: dragDuration,
          alignment: alignment,
          enablePatrolLog: false,
        );
      },
    );
  }

  /// Waits until this finder finds at least one widget.
  ///
  /// Throws a [WaitUntilExistsTimeoutException] if no widgets found.
  ///
  /// Timeout is globally set by [PatrolTesterConfig.existsTimeout] inside
  /// [PatrolTester.config]. If you want to override this global setting, set
  /// [timeout].
  /// If [description] is provided, it replaces the auto-generated step text in
  /// the patrol log and is included in the error message on failure.
  Future<PatrolFinder> waitUntilExists({
    Duration? timeout,
    String? description,
  }) => wrapWithPatrolLog(
    action: 'waitUntilExists',
    color: AnsiCodes.cyan,
    description: description,
    function: () =>
        tester.waitUntilExists(this, timeout: timeout, enablePatrolLog: false),
  );

  /// Waits until this finder finds no widgets, for example until a dialog
  /// closes or a loading indicator goes away.
  ///
  /// Throws a [WaitUntilGoneTimeoutException] if it still finds widgets when
  /// the timeout passes.
  ///
  /// Timeout is globally set by [PatrolTesterConfig.existsTimeout] inside
  /// [PatrolTester.config]. If you want to override this global setting, set
  /// [timeout].
  /// If [description] is provided, it replaces the auto-generated step text in
  /// the patrol log and is included in the error message on failure.
  Future<void> waitUntilGone({Duration? timeout, String? description}) =>
      wrapWithPatrolLog(
        action: 'waitUntilGone',
        color: AnsiCodes.cyan,
        description: description,
        function: () => tester.waitUntilGone(
          this,
          timeout: timeout,
          enablePatrolLog: false,
        ),
      );

  /// Waits until this finder finds at least one visible widget.
  ///
  /// Throws a [WaitUntilVisibleTimeoutException] if more time than specified by
  /// timeout passed and no widgets were found.
  ///

  /// Timeout is globally set by [PatrolTesterConfig.visibleTimeout] inside
  /// [PatrolTester.config]. If you want to override this global setting, set
  /// [timeout].
  /// {@macro patrol_tester.alignment_on_visible_check}
  /// If [description] is provided, it replaces the auto-generated step text in
  /// the patrol log and is included in the error message on failure.
  Future<PatrolFinder> waitUntilVisible({
    Duration? timeout,
    bool enablePatrolLog = true,
    Alignment alignment = Alignment.center,
    String? description,
  }) => wrapWithPatrolLog(
    action: 'waitUntilVisible',
    color: AnsiCodes.cyan,
    description: description,
    function: () => tester.waitUntilVisible(
      this,
      timeout: timeout,
      alignment: alignment,
      enablePatrolLog: false,
    ),
    enablePatrolLog: enablePatrolLog,
  );

  /// Returns a finder matching widget of type [T] which also fulfills
  /// [predicate].
  ///
  /// See also:
  /// * [CommonFinders.byWidgetPredicate]
  PatrolFinder which<T extends Widget>(bool Function(T widget) predicate) {
    return PatrolFinder(
      finder: find.descendant(
        matchRoot: true,
        of: this,
        matching: find.byWidgetPredicate((widget) {
          if (widget is! T) {
            return false;
          }
          final foundWidgets = evaluate().map((e) => e.widget);
          if (!foundWidgets.contains(widget)) {
            return false;
          }
          return predicate(widget);
        }),
      ),
      tester: tester,
    );
  }

  /// If the first widget found by this finder is a [Text] or [RichText] widget,
  /// then this method returns its data.
  ///
  /// If you want to make sure that that widget is visible, first use
  /// [waitUntilVisible] method:
  ///
  /// ```dart
  /// expect((await $(Key('Sign in Button')).waitUntilVisible()).text, 'Sign in');
  /// ```
  ///
  /// Otherwise it throws a [PatrolFinderException].
  String? get text {
    final elements = finder.evaluate();

    if (elements.isEmpty) {
      throw PatrolFinderException('Finder "${toString()}" found no widgets');
    }

    final firstWidget = elements.first.widget;

    if (firstWidget is Text) {
      return firstWidget.data;
    }

    if (firstWidget is RichText) {
      return (firstWidget.text as TextSpan).toPlainText();
    }

    throw PatrolFinderException(
      'The first ${firstWidget.runtimeType} widget resolved by this finder '
      'is not a Text or RichText widget',
    );
  }

  /// Shorthand for [PatrolFinder.resolve].
  PatrolFinder $(dynamic matching) {
    return PatrolFinder.resolve(
      matching: matching,
      tester: tester,
      parentFinder: this,
    );
  }

  /// Returns [PatrolFinder] that this method was called on and which contains
  /// [matching] as a descendant.
  PatrolFinder containing(dynamic matching) {
    return PatrolFinder(
      tester: tester,
      finder: find.ancestor(of: createFinder(matching), matching: finder),
    );
  }

  /// Returns true if this finder finds at least 1 widget.
  bool get exists => evaluate().isNotEmpty;

  /// Returns true if [candidate] is one of the widgets this finder finds.
  ///
  /// Simple finders (key, type, text, ...) check only [candidate], like
  /// [MatchFinder.matches], so offstage widgets match too. Chained finders,
  /// such as `$(#a).$(#b)`, [first], [last] and [at], check [evaluate] and
  /// skip offstage widgets, like the finder itself.
  @override
  bool matches(Element candidate) {
    final finder = this.finder;
    if (finder is MatchFinder) {
      return finder.matches(candidate);
    }

    return evaluate().contains(candidate);
  }

  @override
  String describeMatch(Plurality plurality) => finder.describeMatch(plurality);

  /// Returns true if this finder finds at least 1 visible widget
  /// at the given [alignment].
  ///
  /// {@macro patrol_tester.alignment_on_visible_check}
  bool isVisibleAt({Alignment alignment = Alignment.center}) {
    final isVisible = hitTestable(at: alignment).evaluate().isNotEmpty;
    if (isVisible == true) {
      assert(
        exists == true,
        'visible returned true, but exists returned false',
      );
    }

    return isVisible;
  }

  /// Returns true if this finder finds at least 1 visible widget.
  ///
  /// Will call [isVisibleAt] with [Alignment.center]
  ///
  /// In case this returns false and you are sure that the widget is visible,
  /// try calling [isVisibleAt] with a different [Alignment] parameter.
  bool get visible => isVisibleAt();

  @override
  FinderResult<Element> evaluate() => finder.evaluate();

  @override
  Iterable<Element> findInCandidates(Iterable<Element> candidates) {
    return finder.findInCandidates(candidates);
  }

  @override
  bool tryEvaluate() => finder.tryEvaluate();

  @override
  PatrolFinder get first {
    return _select(
      description: 'first',
      selector: (candidates) => candidates.take(1),
    );
  }

  @override
  PatrolFinder get last {
    return _select(
      description: 'last',
      selector: (candidates) {
        if (candidates.isEmpty) {
          return const Iterable<Element>.empty();
        }

        return [candidates.last] as Iterable<Element>;
      },
    );
  }

  @override
  PatrolFinder at(int index) {
    return _select(
      description: 'index $index',
      selector: (candidates) {
        if (index < 0) {
          return const Iterable<Element>.empty();
        }

        return candidates.skip(index).take(1);
      },
    );
  }

  PatrolFinder _select({
    required String description,
    required Iterable<Element> Function(Iterable<Element> candidates) selector,
  }) {
    return PatrolFinder(
      tester: tester,
      finder: _PatrolSelectorFinder(
        finder,
        selectorDescription: description,
        selector: selector,
      ),
    );
  }

  @override
  FinderResult<Element> get found => finder.found;

  @override
  PatrolFinder hitTestable({Alignment at = Alignment.center}) {
    return PatrolFinder(
      finder: finder.hitTestable(at: at),
      tester: tester,
    );
  }

  @override
  Iterable<Element> get allCandidates => finder.allCandidates;

  @override
  String toString({bool describeSelf = false}) {
    return finder.toString(describeSelf: describeSelf);
  }

  @override
  bool get hasFound => finder.hasFound;

  @override
  void reset() => finder.reset();

  @override
  void runCached(VoidCallback run) => finder.runCached(run);

  @override
  bool get skipOffstage => finder.skipOffstage;

  @override
  // Every Finder must implement it until Flutter drops the legacy Finder API.
  // ignore: deprecated_member_use
  String get description => finder.description;
}

class _PatrolSelectorFinder extends ChainedFinder {
  _PatrolSelectorFinder(
    super.parent, {
    required this.selectorDescription,
    required this.selector,
  });

  final String selectorDescription;
  final Iterable<Element> Function(Iterable<Element> candidates) selector;

  @override
  Iterable<Element> filter(Iterable<Element> parentCandidates) =>
      selector(parentCandidates);

  @override
  String describeMatch(Plurality plurality) {
    return '${parent.describeMatch(plurality)} '
        '(ignoring all but $selectorDescription)';
  }

  @override
  String get description => describeMatch(Plurality.many);
}

/// Useful methods that make chained finders more readable.
extension ActionCombiner on Future<PatrolFinder> {
  /// Same as [PatrolFinder.tap], but on a [PatrolFinder] which is not yet
  /// visible.
  Future<void> tap({
    SettlePolicy? settlePolicy,
    Duration? visibleTimeout,
    Duration? settleTimeout,
    Alignment alignment = Alignment.center,
    String? description,
  }) async {
    await (await this).tap(
      settlePolicy: settlePolicy,
      visibleTimeout: visibleTimeout,
      settleTimeout: settleTimeout,
      alignment: alignment,
      description: description,
    );
  }

  /// Same as [PatrolFinder.enterText], but on a [PatrolFinder] which is not yet
  /// visible.
  Future<void> enterText(
    String text, {
    SettlePolicy? settlePolicy,
    Duration? visibleTimeout,
    Duration? settleTimeout,
    Alignment alignment = Alignment.center,
    bool hideKeyboard = true,
    String? description,
  }) async {
    await (await this).enterText(
      text,
      settlePolicy: settlePolicy,
      visibleTimeout: visibleTimeout,
      settleTimeout: settleTimeout,
      alignment: alignment,
      hideKeyboard: hideKeyboard,
      description: description,
    );
  }
}
