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

A file counts as a Patrol test when it imports `package:patrol`, directly or
through a library that exports it, like a shared `common.dart`. Rules about
finders and actions apply wherever a `PatrolTester` named `$` is in scope: a
test callback, a helper that takes `$`, or a class with a `$` field, like a
test module.

| Rule | On by default | Quick fix |
|---|---|---|
| `avoid_test_widgets_in_patrol_tests` | yes | yes |
| `avoid_binding_init_in_patrol_tests` | yes | yes |
| `avoid_run_app_in_patrol_tests` | yes | when `$` is in scope |
| `avoid_flutter_error_override_in_patrol_tests` | yes | no |
| `avoid_slash_in_patrol_test_names` | yes | no |
| `unique_patrol_test_names` | yes | no |
| `patrol_test_file_not_found` | yes | no |
| `prefer_patrol_finder_shorthand` | yes | yes |
| `prefer_patrol_finders` | yes | yes |
| `prefer_patrol_actions` | yes | yes |
| `avoid_redundant_waits` | yes | yes |
| `prefer_permission_helpers` | yes | yes |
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
tests in one group can't have the same name. Tests with a `variant` are
skipped, because each variant gets its own name.

**`patrol_test_file_not_found`**: a file in the Patrol test directory
(`patrol_test/`, or `test_directory` in the `patrol` section of
`pubspec.yaml`) whose `main()` declares tests, but whose name doesn't end with
`_test.dart` (or `test_file_suffix`), so `patrol test` skips it.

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

### Simpler tests

**`avoid_redundant_waits`**: `await $(#login).waitUntilVisible();` right before
`await $(#login).tap();` is redundant: `tap()`, `enterText()` and `longPress()`
wait until the widget is visible. The fix removes the wait.

**`prefer_permission_helpers`**: answer a permission dialog with
`$.platform.mobile.grantPermissionWhenInUse()`,
`grantPermissionOnlyThisTime()` or `denyPermission()` instead of tapping its
button by text, like `$.platform.mobile.tap(Selector(text: 'Allow'))`. These
methods find the button on Android and iOS.

**`avoid_hardcoded_delays`** (off by default): `Future.delayed()` and `sleep()`
in test code. A fixed delay is too short on a slow device and wastes time on a
fast one. It's off by default because a test that waits for something outside
the app, like a mocked location, can have no better way to wait.

[Patrol]: https://pub.dev/packages/patrol
[patrol_finders]: https://pub.dev/packages/patrol_finders
[analyzer plugin]: https://dart.dev/tools/analyzer-plugins
