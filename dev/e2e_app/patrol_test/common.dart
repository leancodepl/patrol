import 'package:e2e_app/main.dart';
// package:material_ui needs Flutter 3.47+, above the supported minimum.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meta/meta.dart';
import 'package:patrol/patrol.dart';

export 'package:flutter_test/flutter_test.dart';
export 'package:patrol/patrol.dart';

final _patrolTesterConfig = PatrolTesterConfig(printLogs: true);

Future<void> createApp(PatrolIntegrationTester $) async {
  await setUpTimezone();
  await $.pumpWidgetAndSettle(const ExampleApp());
}

/// Starts the app, then taps the counter, enters text and scrolls a screen
/// down and back: Dart-side (Flutter) interactions only, shared by the desktop
/// tests (macOS, Linux).
Future<void> tapAround(PatrolIntegrationTester $) async {
  await createApp($);
  await $.waitUntilVisible($(#counterText));

  expect($(#counterText).text, '0');

  await $(FloatingActionButton).tap();

  expect($(#counterText).text, '1');

  await $(#textField).enterText('Hello, Flutter!');
  expect($('Hello, Flutter!'), findsOneWidget);

  await $('Open scrolling screen').scrollTo().tap();
  await $.waitUntilVisible($(#topText));

  await $.scrollUntilVisible(finder: $(#bottomText));

  await $.tap($(#backButton));
  await $.scrollUntilVisible(
    finder: $(#counterText),
    scrollDirection: AxisDirection.up,
  );
}

@isTest
void patrol(
  String description,
  Future<void> Function(PatrolIntegrationTester) callback, {
  bool? skip,
  List<String> tags = const [],
}) {
  patrolTest(
    description,
    config: _patrolTesterConfig,
    skip: skip,
    callback,
    tags: tags,
  );
}
