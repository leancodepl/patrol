import 'package:flutter/foundation.dart';

typedef K = Keys;

class Keys {
  const Keys();

  static const topText = Key('topText');
  static const refreshText = Key('refreshText');
  static const bottomText = Key('bottomText');
  static const backButton = Key('backButton');

  // at() finder screen
  static const atFinderFirstItemTapped = Key('atFinderFirstItemTapped');
  static const atFinderItem = Key('atFinderItem');
  static const atFinderScreenButton = Key('atFinderScreenButton');
  static const atFinderSecondItemTapped = Key('atFinderSecondItemTapped');

  // autofocus text field flow
  static const usernameTextField = Key('usernameTextField');
  static const usernameNextButton = Key('usernameNextButton');
  static const passwordTextField = Key('passwordTextField');
  static const passwordNextButton = Key('passwordNextButton');
  static const welcomeText = Key('welcomeText');

  // main screen
  static const scaffold = Key('scaffold');
  static const listViewKey = Key('listViewKey');
  static const appVersion = Key('appVersion');
  static const counterText = Key('counterText');
  static const textField = Key('textField');
  static const box1 = Key('box1');
  static const box2 = Key('box2');
  static const tile1 = Key('tile1');
  static const tile2 = Key('tile2');
  static const icon1 = Key('icon1');
  static const icon2 = Key('icon2');
  static const cameraFeaturesButton = Key('cameraFeaturesButton');
  static const textfieldsScreenButton = Key('textfieldsScreenButton');
  static const openExternalAppScreenButton = Key('openExternalAppScreenButton');

  // file picker screen
  static const filePickerScreenButton = Key('filePickerScreenButton');
  static const filePickerStatusText = Key('filePickerStatusText');
  static const pickFileButton = Key('pickFileButton');

  // text fields screen
  static const textField1 = Key('textField1');
  static const textField2 = Key('textField2');
  static const buttonFocus = Key('buttonFocus');
  static const buttonUnfocus = Key('buttonUnfocus');

  // permissions screen
  static const statusText = Key('statusText');
  static const cameraPermissionTile = Key('camera');
  static const microphonePermissionTile = Key('microphone');
  static const locationPermissionTile = Key('location');
  static const locationAlwaysPermissionTile = Key('locationAlways');
  static const galleryPermissionTile = Key('gallery');
  static const batteryPermissionTile = Key('battery');
  static const permissionsScreen = Key('permissionsScreen');
  static const requestCameraPermissionButton = Key(
    'requestCameraPermissionButton',
  );
  static const requestMicrophonePermissionButton = Key(
    'requestMicrophonePermissionButton',
  );
  static const requestLocationPermissionButton = Key(
    'requestLocationPermissionButton',
  );
  static const requestLocationAlwaysPermissionButton = Key(
    'requestLocationAlwaysPermissionButton',
  );
  static const requestGalleryPermissionButton = Key(
    'requestGalleryPermissionButton',
  );
  static const requestBatteryPermissionButton = Key(
    'requestBatteryPermissionButton',
  );

  // location screen
  static const grantLocationPermissionButton = Key(
    'grantLocationPermissionButton',
  );

  // notifications screen
  static const showNotificationNowButton = Key('showNotificationNowButton');
  static const showNotificationLaterButton = Key('showNotificationLaterButton');
  static const showNotificationNowButton2 = Key('showNotificationNowButton2');
  static const showNotificationLaterButton2 = Key(
    'showNotificationLaterButton2',
  );

  // macOS native alert
  static const showNativeAlertButton = Key('showNativeAlertButton');
  static const nativeAlertResult = Key('nativeAlertResult');

  // camera screen
  static const cameraScaffold = Key('cameraScaffold');
  static const takePhotoButton = Key('takePhotoButton');
  static const chooseFromGalleryButton = Key('chooseFromGalleryButton');
  static const pickMultiplePhotosButton = Key('pickMultiplePhotosButton');
  static const smallImagePreview = Key('smallImagePreview');
  static const selectedPhotosCount = Key('selectedPhotosCount');

  // mobile keyboard enter test
  static const textFields = [
    Key('textField0'),
    Key('textField1'),
    Key('textField2'),
    Key('textField3'),
    Key('textField4'),
    Key('textField5'),
    Key('textField6'),
    Key('textField7'),
    Key('textField8'),
    Key('textField9'),
    Key('textField10'),
  ];

  // external app screen
  static const openIosSettingsButton = Key('openIosSettingsButton');
  static const externalAppStatusText = Key('externalAppStatusText');

  // cursor blink screen
  static const materialTextField = Key('materialTextField');
  static const cupertinoTextField = Key('cupertinoTextField');
  static const cursorBlinkCounterButton = Key('cursorBlinkCounterButton');
}

class AtFinderItemKey extends ValueKey<int> {
  const AtFinderItemKey(super.value);
}
