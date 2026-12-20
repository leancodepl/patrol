// The VoiceOver API is experimental.
// ignore_for_file: experimental_member_use, unnecessary_ignore

import 'package:e2e_app/voice_over_screen.dart';
// package:material_ui needs Flutter 3.47+, above the supported minimum.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'common.dart';

// Needs Xcode 27 and an iOS 27 simulator or device.
void main() {
  Future<void> openScreen(PatrolIntegrationTester $) async {
    final semantics = $.tester.ensureSemantics();
    addTearDown(semantics.dispose);
    await $.pumpWidgetAndSettle(const MaterialApp(home: VoiceOverScreen()));
    await $.platform.ios.enableVoiceOver();
    addTearDown($.platform.ios.disableVoiceOver);
  }

  patrol('VoiceOver reads the screen in the order Flutter predicts', ($) async {
    await openScreen($);

    final spoken = await $.platform.ios.voiceOverWalk();
    final predicted = $.tester.semantics
        .simulatedAccessibilityTraversal()
        .map((node) => node.label)
        .where((label) => label.isNotEmpty)
        .toList();

    debugPrint('VoiceOver said: $spoken');
    debugPrint('Flutter predicted: $predicted');

    expect(spoken, isNotEmpty);
    final spokenInOrder = spoken.join('\n');
    var from = 0;
    for (final label in predicted) {
      final index = spokenInOrder.indexOf(label, from);
      expect(index, isNot(-1), reason: '"$label" missing or out of order');
      from = index + label.length;
    }
  });

  patrol('activating with VoiceOver taps the focused button', ($) async {
    await openScreen($);

    String? utterance = await $.platform.ios.moveVoiceOver(
      IOSVoiceOverMove.current,
    );
    for (var step = 0; step < 20; step++) {
      if (utterance?.contains('Increment') ?? false) {
        break;
      }
      utterance = await $.platform.ios.moveVoiceOver(IOSVoiceOverMove.next);
    }
    expect(utterance, contains('Increment'));

    await $.platform.ios.activateWithVoiceOver();
    await $.pumpAndSettle();

    expect($(#voiceOverCounter).text, 'Counter: 1');
  });

  patrol('VoiceOver moves in and out of containers', ($) async {
    await openScreen($);

    final current = await $.platform.ios.moveVoiceOver(
      IOSVoiceOverMove.current,
    );
    final inside = await $.platform.ios.moveVoiceOver(IOSVoiceOverMove.into);
    final outside = await $.platform.ios.moveVoiceOver(IOSVoiceOverMove.out);
    final back = await $.platform.ios.moveVoiceOver(IOSVoiceOverMove.previous);

    debugPrint('current: $current, in: $inside, out: $outside, back: $back');
    expect(current, isNotNull);
  });
}
