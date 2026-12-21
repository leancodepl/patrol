import 'package:e2e_app/keys.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../common.dart';

const _iterations = 3;
const _dialogTimeout = Duration(seconds: 10);

// Needs `--clear-permissions`: every case must see both location dialogs again.
void main() {
  for (var i = 1; i <= _iterations; i++) {
    patrol('grants location when in use, then always ($i of $_iterations)', (
      $,
    ) async {
      await _forgetAlwaysRequest();
      expect(await Permission.locationWhenInUse.isGranted, isFalse);
      expect(await Permission.locationAlways.isGranted, isFalse);

      await createApp($);
      await $('Open permissions screen').scrollTo().tap();

      await $(K.requestLocationPermissionButton).scrollTo().tap();
      expect(
        await $.platform.mobile.isPermissionDialogVisible(
          timeout: _dialogTimeout,
        ),
        isTrue,
        reason: 'When In Use dialog not shown',
      );
      await $.platform.mobile.grantPermissionWhenInUse();
      await $(
        K.locationPermissionTile,
      ).$(K.statusText).$('Granted').waitUntilVisible();

      await $(K.requestLocationAlwaysPermissionButton).scrollTo().tap();
      expect(
        await $.platform.mobile.isPermissionDialogVisible(
          timeout: _dialogTimeout,
        ),
        isTrue,
        reason: 'Change to Always Allow dialog not shown',
      );
      await $.platform.mobile.grantPermissionAlways();
      // permission_handler completes the Always request before the user
      // answers, so read the status again instead of trusting the tile.
      expect(await _waitForLocationAlways(), isTrue);
    }, tags: ['ios', 'simulator']);
  }
}

// Workaround for https://github.com/Baseflow/flutter-permission-handler/issues/1602:
// permission_handler remembers in NSUserDefaults that it asked for Always and
// never asks again, even after --clear-permissions resets the permission.
// Remove the flag once per launch, before the first Always request. Drop this
// once https://github.com/Baseflow/flutter-permission-handler/pull/1603 ships.
Future<void> _forgetAlwaysRequest() => SharedPreferencesAsync().remove(
  'org.baseflow.permission_handler_apple.permission_requested',
);

Future<bool> _waitForLocationAlways() async {
  final deadline = DateTime.now().add(_dialogTimeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await Permission.locationAlways.isGranted) {
      return true;
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  return false;
}
