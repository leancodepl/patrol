import 'dart:async';

import 'package:permission_handler/permission_handler.dart';

import '../common.dart';

void main() {
  patrol('denyPermission closes only the current dialog', ($) async {
    await createApp($);

    // Android shows one dialog after the other for this request.
    unawaited([Permission.camera, Permission.microphone].request());

    await $.platform.mobile.denyPermission();
    expect(await $.platform.mobile.isPermissionDialogVisible(), isTrue);

    await $.platform.mobile.denyPermission();
    expect(await $.platform.mobile.isPermissionDialogVisible(), isFalse);
  }, tags: ['android', 'emulator', 'physical_device']);
}
