// The VoiceOver API is experimental.
// ignore_for_file: experimental_member_use, unnecessary_ignore

import 'package:e2e_app/voice_over_screen.dart';
// package:material_ui needs Flutter 3.47+, above the supported minimum.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'common.dart';

Iterable<String> _labels(IOSNativeView view) sync* {
  if (view.label.isNotEmpty) {
    yield '${view.elementType.name}:${view.label}';
  }
  for (final child in view.children) {
    yield* _labels(child);
  }
}

Future<List<String>> _tree(PatrolIntegrationTester $) async {
  final response = await $.platform.ios.getNativeViews(null);
  return response.roots.expand(_labels).toList();
}

// Probe for the VoiceOver spike. Needs Xcode 27 and iOS 27.
void main() {
  patrol('probe: Flutter elements in the native tree', ($) async {
    await $.pumpWidgetAndSettle(const MaterialApp(home: VoiceOverScreen()));
    final plain = await _tree($);

    final semantics = $.tester.ensureSemantics();
    await $.pumpAndSettle();
    final withSemantics = await _tree($);

    await $.platform.ios.enableVoiceOver();
    await $.pumpAndSettle();
    final withVoiceOver = await _tree($);
    final speech = await $.platform.ios.moveVoiceOver(IOSVoiceOverMove.next);
    await $.platform.ios.disableVoiceOver();
    semantics.dispose();

    fail(
      'PROBE plain=$plain | semantics=$withSemantics | '
      'voiceOver=$withVoiceOver | next=$speech',
    );
  });
}
