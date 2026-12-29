# patrol_lints

Lint rules and quick fixes for tests written with [Patrol] and
[patrol_finders]. They catch mistakes that break Patrol tests and keep the
tests on the Patrol API, so you don't have to point them out in every review,
or explain them to a coding agent.

## Installation

`patrol_lints` is an [analyzer plugin], so it needs Dart 3.10 (Flutter 3.38) or
newer. Enable it in the `analysis_options.yaml` at the root of your package:

```yaml
plugins:
  patrol_lints: ^0.1.0
```

You don't add it to `pubspec.yaml`: the analysis server downloads it. Restart
the analysis server in your IDE after you enable it. `dart analyze` and
`flutter analyze` report its diagnostics too.

The rules that are off by default are turned on in the `diagnostics` section,
and any rule can be turned off there:

```yaml
plugins:
  patrol_lints:
    version: ^0.1.0
    diagnostics:
      avoid_hardcoded_delays: true
      prefer_patrol_actions: false
```

To ignore a single diagnostic, prefix its name with `patrol_lints/`:

```dart
// ignore: patrol_lints/avoid_flutter_error_override_in_patrol_tests
FlutterError.onError = originalOnError;
```

## Quick fixes

Quick fixes are offered in the IDE. `dart fix` doesn't apply fixes of analyzer
plugins yet, so every message says what to change, which is enough for a coding
agent that only runs `dart analyze`.

## Rules

A file counts as a Patrol test when it declares a test with `patrolTest`, or
with your own helper that wraps it. A file in the Patrol test directory
(`patrol_test/`, or `test_directory` in the `patrol` section of `pubspec.yaml`)
also counts when it imports `package:patrol`, directly or through a library that
exports it. Elsewhere the import isn't enough: a unit test can have it through a
shared helper and still run with `flutter test`. Rules about
finders and actions apply wherever a `PatrolTester` named `$` is in scope: a
test callback, a helper that takes `$`, a class with a `$` field, like a test
module, or a variable, like `final $ = PatrolTester(tester: tester);`. They
don't need `package:patrol`, so they also apply to widget and golden tests that
use only `patrol_finders`.

| Rule | On by default | Quick fix |
|---|---|---|
| `avoid_test_widgets_in_patrol_tests` | yes | yes |
| `avoid_binding_init_in_patrol_tests` | yes | yes |
| `avoid_run_app_in_patrol_tests` | yes | when `$` is in scope |
| `avoid_flutter_error_override_in_patrol_tests` | yes | no |
| `avoid_slash_in_patrol_test_names` | yes | no |
| `unique_patrol_test_names` | yes | no |
| `patrol_test_file_not_found` | yes | no |
| `patrol_test_name_too_long` | yes | no |
| `prefer_patrol_set_up` | yes | yes |
| `await_patrol_actions` | yes | in async functions |
| `patrol_tester_config_print_logs` | yes | yes |
| `scroll_view_needs_scrollable` | yes | yes |
| `valid_patrol_tags` | yes | no |
| `unique_test_keys` | yes | no |
| `prefer_patrol_finder_shorthand` | yes | yes |
| `prefer_patrol_finders` | yes | yes |
| `prefer_patrol_actions` | yes | yes |
| `prefer_patrol_widget_test` | yes | yes |
| `patrol_tester_named_dollar` | yes | yes |
| `avoid_redundant_waits` | yes | yes |
| `prefer_permission_helpers` | yes | yes |
| `prefer_patrol_target_platform` | yes | for Android, iOS, macOS and web |
| `prefer_chained_patrol_actions` | yes | yes |
| `prefer_cross_platform_selector` | yes | where the type allows `Selector` |
| `avoid_hardcoded_delays` | no | no |

### Mistakes that break tests

**`avoid_test_widgets_in_patrol_tests`**: `testWidgets` in a Patrol test file
runs without the Patrol binding, and the native test runner can hang on it. The
fix turns it into `patrolTest` and the `WidgetTester` into `$.tester`.

**`avoid_binding_init_in_patrol_tests`**: `patrolTest` initializes
`PatrolBinding`, so a test must not initialize
`IntegrationTestWidgetsFlutterBinding`, `WidgetsFlutterBinding` or another
binding. The fix removes the call.

**`avoid_run_app_in_patrol_tests`**: a test pumps the app with
`$.pumpWidgetAndSettle(app)`, not `runApp(app)`.

**`avoid_flutter_error_override_in_patrol_tests`**: the test framework learns
about failures through `FlutterError.onError`. A test that replaces it, for
example through Crashlytics setup copied from `main()`, can't fail, or hangs.

**`avoid_slash_in_patrol_test_names`**: Patrol refuses to run a test whose name,
or the name of its group, contains `/`.

**`unique_patrol_test_names`**: Patrol tells tests apart by their names, so two
tests, or two groups, in one group can't have the same name. Tests with a
`variant` are skipped, because each variant gets its own name.

**`patrol_test_name_too_long`**: Patrol cuts the full name of a test to 190
characters, so two tests can end up with the same name. The full name is the
path of the file in the test directory (like `features.login_test`), the names
of the groups and the name of the test.

These three rules also check tests and groups declared through your own
helpers that wrap `patrolTest` or `group`, in any shape and in any file:

```dart
// common.dart
void appTest(String description, PatrolTesterCallback body) =>
    patrolTest('app: $description', body);

// login_test.dart
appTest('login', ($) async { ... }); // full name: 'app: login'
```

The rules read the helper and follow how it builds the name from its
parameters, including helpers that call other helpers. When the name is
computed in a way they can't follow, like with a value known only at runtime,
the rules skip that test. In the IDE, after you change only the body of a
helper, diagnostics in the files that use it can stay out of date until you
edit those files or restart the analysis server. `dart analyze` is always up
to date.

**`prefer_patrol_set_up`**: `setUp` and `tearDown` run for every test in the
app, also the tests that the native runner doesn't run at the moment, so their
side effects happen once per test in the app. `patrolSetUp` and
`patrolTearDown` run only for the test that runs.

**`await_patrol_actions`**: a Patrol action without `await`, like
`$(#login).tap();`. The test goes on before the action ends, and its errors are
lost.

**`patrol_tester_config_print_logs`**: the default config of `patrolTest`
prints the test steps, but a new `PatrolTesterConfig` doesn't. The fix adds
`printLogs: true`.

**`scroll_view_needs_scrollable`**: `ListView`, `GridView` and other scroll
views build a `Scrollable` but aren't one, so `scrollTo(view: $(ListView))`
can't scroll. The fix adds `.$(Scrollable)`.

**`valid_patrol_tags`**: tags must be Dart identifiers, which may also contain
hyphens, or `--tags` can't select them.

**`unique_test_keys`**: two `Key` fields of a class, like a class of test keys,
with the same value. A finder for either key finds the widgets of both.

**`patrol_test_file_not_found`**: a file in the Patrol test directory
(`patrol_test/`, or `test_directory` in the `patrol` section of
`pubspec.yaml`) whose `main()` declares tests, also through a helper that wraps
`patrolTest`, but whose name doesn't end with
`_test.dart` (or `test_file_suffix`), so `patrol test` skips it.

**`prefer_patrol_target_platform`**: `Platform.isIOS`, `defaultTargetPlatform`
or `kIsWeb` in `skip:` of a Patrol test, or in an `if` around one. Build-time
test discovery registers the tests on your computer too, where these describe
the computer, so the manifest and the device disagree about which tests exist.
`patrolTargetPlatform` describes the device in both runs:
`skip: Platform.isIOS` becomes
`skip: patrolTargetPlatform == PatrolTargetPlatform.iOS`.

### Patrol API instead of flutter_test

**`prefer_patrol_finder_shorthand`**: `$()` takes keys, text, types, icons and
widgets directly, so there is no need to wrap a `find.*` finder in it:

| Before | After |
|---|---|
| `$(find.byKey(key))` | `$(key)` |
| `$(find.byKey(Key('login')))`, `$(Key('login'))`, `$(ValueKey('login'))` | `$(#login)` |
| `$(find.text('Log in'))` | `$('Log in')` |
| `$(find.byType(TextField))` | `$(TextField)` |
| `$(find.byIcon(Icons.add))` | `$(Icons.add)` |
| `$(find.textContaining(RegExp('in')))` | `$(RegExp('in'))` |
| `$(find.byWidget(widget))` | `$(widget)` |
| `$(find.descendant(of: find.byType(A), matching: find.text('b')))` | `$(A).$('b')` |
| `$($(#a))` | `$(#a)` |

It also applies to `.$()` and `.containing()` of a finder. A finder with
arguments that `$()` can't express, like `skipOffstage: false`, is left alone.
`$()` finds text in `RichText` too, like `find.text(..., findRichText: true)`.

**`prefer_patrol_finders`**: a `find.*` finder used outside `$()`, as in
`expect(find.text('a'), findsOneWidget)`, becomes `expect($('a'), findsOneWidget)`.

**`prefer_patrol_actions`**: `WidgetTester` actions where Patrol has its own:
`$.tester.tap(find.byKey(key))` becomes `$(key).tap()`, and
`$.tester.pumpAndSettle()` becomes `$.pumpAndSettle()`. Patrol actions wait for
the widget to be visible and settle afterwards.

**`prefer_patrol_widget_test`**: a `testWidgets` that creates its own
`PatrolTester(tester: tester)` becomes a `patrolWidgetTest`.

**`patrol_tester_named_dollar`**: name the tester of `patrolTest` and
`patrolWidgetTest` `$`, as all Patrol examples do. The rules about finders and
actions look for `$`.

### Simpler tests

**`avoid_redundant_waits`**: `await $(#login).waitUntilVisible();` right before
`await $(#login).tap();` is redundant: `tap()`, `enterText()` and `longPress()`
wait until the widget is visible. The fix removes the wait.

**`prefer_permission_helpers`**: answer a permission dialog with
`$.platform.mobile.grantPermissionWhenInUse()`,
`grantPermissionOnlyThisTime()` or `denyPermission()` instead of tapping its
button by text, like `$.platform.mobile.tap(Selector(text: 'Allow'))`. These
methods find the button on Android and iOS. 'Allow only while using the app'
isn't reported, because it is also an option in Android Settings, where these
methods don't find it.

**`prefer_chained_patrol_actions`**: `tap()` and `enterText()` work on a
`Future<PatrolFinder>` too, so `await (await $(#save).scrollTo()).tap();`, or
`await $(#save).scrollTo();` followed by `await $(#save).tap();`, becomes
`await $(#save).scrollTo().tap();`.

**`prefer_cross_platform_selector`**:
`MobileSelector(android: AndroidSelector(text: x), ios: IOSSelector(label: x))`
with the same `x` becomes `Selector(text: x)`. On iOS, `text` matches the
label, title, value or placeholder value, so it can find a bit more than
`label` alone. The fix is offered only where any `CompoundSelector` is
accepted, like in `tap()`. Elsewhere, like in a getter that returns
`MobileSelector`, change the declared type too.

**`avoid_hardcoded_delays`** (off by default): `Future.delayed()` and `sleep()`
in test code. A fixed delay is too short on a slow device and wastes time on a
fast one. It's off by default because a test that waits for something outside
the app, like a mocked location, can have no better way to wait.

[Patrol]: https://pub.dev/packages/patrol
[patrol_finders]: https://pub.dev/packages/patrol_finders
[analyzer plugin]: https://dart.dev/tools/analyzer-plugins
