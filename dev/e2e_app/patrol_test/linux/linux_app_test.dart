import 'dart:io';

import '../common.dart';

void main() {
  patrol('taps around', ($) async {
    await tapAround($);
  }, tags: ['linux']);

  patrol('native actions throw on Linux', ($) async {
    await createApp($);
    await $.waitUntilVisible($(#counterText));

    expect(Platform.isLinux, isTrue);

    // Every unsupported action on Linux ends with the same hint. Only that part
    // is matched, so the wording of each message can change without breaking
    // this test.
    final unsupported = throwsA(
      isA<UnsupportedError>().having(
        (e) => e.message,
        'message',
        contains('only Dart-side (Flutter) interactions on Linux'),
      ),
    );

    // An Android and iOS action (PlatformAction.mobile).
    await expectLater(() => $.platform.mobile.pressHome(), unsupported);
    // A cross-platform action without a Linux branch (PlatformAction.safe).
    await expectLater(() => $.platform.tap(Selector(text: 'Add')), unsupported);
    // An action for one platform only (PlatformAction.call).
    expect(() => $.platform.action(android: () {}), unsupported);
  }, tags: ['linux']);

  patrol('skipped test is reported', skip: true, ($) async {
    await createApp($);
    await $.waitUntilVisible($(#counterText));
  }, tags: ['linux']);
}
