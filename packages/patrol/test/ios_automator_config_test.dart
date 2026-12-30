import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/src/platform/ios/ios_automator_config.dart';

void main() {
  group('IOSAutomatorConfig', () {
    test('copyWith keeps bundleId and iosInstalledApps', () {
      const config = IOSAutomatorConfig(
        bundleId: 'com.example.app',
        iosInstalledApps: '["com.apple.Preferences","com.example.app"]',
      );

      final copy = config.copyWith(findTimeout: const Duration(seconds: 1));

      expect(copy.findTimeout, const Duration(seconds: 1));
      expect(copy.bundleId, 'com.example.app');
      expect(
        copy.iosInstalledApps,
        '["com.apple.Preferences","com.example.app"]',
      );
    });

    test('copyWith overrides bundleId and iosInstalledApps', () {
      const config = IOSAutomatorConfig(
        bundleId: 'com.example.app',
        iosInstalledApps: '["com.example.app"]',
      );

      final copy = config.copyWith(
        bundleId: 'com.example.other',
        iosInstalledApps: '["com.example.other"]',
      );

      expect(copy.bundleId, 'com.example.other');
      expect(copy.iosInstalledApps, '["com.example.other"]');
    });

    test('copyWith does not turn the default port into an explicit one', () {
      const config = IOSAutomatorConfig();

      final copy = config.copyWith(findTimeout: const Duration(seconds: 1));

      expect(copy.portOverride, isNull);
    });

    test('copyWith keeps an explicit port', () {
      const config = IOSAutomatorConfig(port: '9000');

      final copy = config.copyWith(findTimeout: const Duration(seconds: 1));

      expect(copy.portOverride, '9000');
    });
  });
}
