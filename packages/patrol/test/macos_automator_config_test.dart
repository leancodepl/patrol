import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/src/platform/macos/macos_automator_config.dart';

void main() {
  group('MacOSAutomatorConfig', () {
    test('copyWith does not turn the default port into an explicit one', () {
      const config = MacOSAutomatorConfig();

      final copy = config.copyWith(findTimeout: const Duration(seconds: 1));

      expect(copy.portOverride, isNull);
    });

    test('copyWith keeps an explicit port', () {
      const config = MacOSAutomatorConfig(port: '9000');

      final copy = config.copyWith(findTimeout: const Duration(seconds: 1));

      expect(copy.portOverride, '9000');
    });
  });
}
