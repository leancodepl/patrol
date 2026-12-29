# patrol_lints example

Enable the plugin in the `analysis_options.yaml` at the root of the package
with your Patrol tests:

```yaml
plugins:
  patrol_lints: ^0.1.0
```

Restart the analysis server in your IDE. In a test like this one:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('signs in', ($) async {
    await $.pumpWidgetAndSettle(const MyApp());

    await $(find.byKey(const Key('email'))).enterText('user@example.com');
    $(#signIn).tap();
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(find.text('Welcome'), findsOneWidget);
  });
}
```

`dart analyze`, `flutter analyze` and the IDE report:

```text
info - Pass this to `$()` in its shorter form: `#email`. - patrol_lints/prefer_patrol_finder_shorthand
warning - Await this Patrol action: without `await` the test goes on before it ends, and its errors are lost. - patrol_lints/await_patrol_actions
info - Use the Patrol finder `$('Welcome')` instead of the flutter_test finder. - patrol_lints/prefer_patrol_finders
```

`avoid_hardcoded_delays`, which is off by default, would also flag the
`Future.delayed`. Turn it on in the `diagnostics` section:

```yaml
plugins:
  patrol_lints:
    version: ^0.1.0
    diagnostics:
      avoid_hardcoded_delays: true
```

In the IDE, every diagnostic above has a quick fix. After the fixes the test
reads:

```dart
void main() {
  patrolTest('signs in', ($) async {
    await $.pumpWidgetAndSettle(const MyApp());

    await $(#email).enterText('user@example.com');
    await $(#signIn).tap();
    await Future<void>.delayed(const Duration(seconds: 2));
    expect($('Welcome'), findsOneWidget);
  });
}
```

See the [package README](../README.md) for all the rules.
