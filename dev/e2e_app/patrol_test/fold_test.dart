// The fold API is experimental. Flutter 3.38 doesn't report it yet.
// ignore_for_file: experimental_member_use, unnecessary_ignore

import 'dart:io';

// package:material_ui needs Flutter 3.47+, above the supported minimum.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'common.dart';

// Needs a foldable device, such as the iPhone Duo or a Pixel Fold. On iOS, needs Xcode 27.3+.
void main() {
  patrol('app moves between the displays when the device folds', ($) async {
    await createApp($);

    await $.platform.mobile.setFoldPosture(FoldPosture.closed);
    final closedSize = $.tester.view.physicalSize;
    final closedFrame = await _getAppFrame($);

    await $.platform.mobile.setFoldPosture(FoldPosture.open);
    final openSize = $.tester.view.physicalSize;
    expect(openSize, isNot(closedSize));
    expect(await _getAppFrame($), isNot(closedFrame));

    await $(FloatingActionButton).tap();
    expect($(#counterText).text, '1');

    await $.platform.mobile.setFoldPosture(FoldPosture.halfOpen);
    expect($.tester.view.physicalSize, openSize);

    await $.platform.mobile.setFoldPosture(FoldPosture.closed);
    expect($.tester.view.physicalSize, closedSize);
    expect(await _getAppFrame($), closedFrame);

    await $(FloatingActionButton).tap();
    expect($(#counterText).text, '2');

    if (Platform.isAndroid) {
      await $.platform.android.resetFoldPosture();
    }
  }, tags: ['android', 'ios', 'foldable']);
}

Future<Rectangle> _getAppFrame(PatrolIntegrationTester $) async {
  if (Platform.isAndroid) {
    // The roots include system windows.
    final appId = $.platform.android.resolvedAppId;
    final views = await $.platform.android.getNativeViews(null);

    return views.roots
        .firstWhere((view) => view.applicationPackage == appId)
        .visibleBounds;
  }

  final views = await $.platform.ios.getNativeViews(null);

  return views.roots.first.frame;
}
