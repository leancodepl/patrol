import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart' show PatrolActionException;
import 'package:patrol/src/platform/macos/macos_automator_config.dart';
import 'package:patrol/src/platform/macos/macos_automator_native.dart';

const _appUnderTest = 'com.example.app';
const _otherApp = 'com.apple.UserNotificationCenter';

/// Fake native server: only [alertOwner] shows an alert.
class _FakeServer {
  _FakeServer(this.alertOwner);

  final String alertOwner;
  final requests = <(String, Map<String, dynamic>)>[];
  late final HttpServer _server;

  int get port => _server.port;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      final body =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      final name = request.uri.pathSegments.last;
      requests.add((name, body));

      final selector = body['selector'] as Map<String, dynamic>?;
      final found = switch (name) {
        'waitUntilVisible' =>
          body['appId'] == alertOwner && selector?['elementType'] == 'alert',
        'tap' => body['appId'] == alertOwner,
        _ => true,
      };
      request.response.statusCode = found ? 200 : 404;
      await request.response.close();
    });
  }

  Future<void> stop() => _server.close(force: true);
}

void main() {
  late _FakeServer server;
  late MacOSAutomator automator;

  setUp(() async {
    server = _FakeServer(_otherApp);
    await server.start();
    automator = MacOSAutomator(
      config: MacOSAutomatorConfig(
        bundleId: _appUnderTest,
        host: InternetAddress.loopbackIPv4.address,
        port: '${server.port}',
        findTimeout: const Duration(milliseconds: 10),
        logger: (_) {},
      ),
    );
  });

  tearDown(() => server.stop());

  test('tapAlertButton looks for the alert in the app with appId', () async {
    await automator.tapAlertButton('Continue', appId: _otherApp);

    final waits = server.requests.where((r) => r.$1 == 'waitUntilVisible');
    expect(waits.map((r) => r.$2['appId']), everyElement(_otherApp));
    expect(server.requests.last.$1, 'tap');
    expect(server.requests.last.$2['appId'], _otherApp);
  });

  test('isAlertVisible defaults to the app under test', () async {
    expect(await automator.isAlertVisible(), isFalse);
    expect(await automator.isAlertVisible(appId: _otherApp), isTrue);

    expect(server.requests.first.$2['appId'], _appUnderTest);
  });

  test('tapAlertButton without appId does not see other apps', () async {
    await expectLater(
      automator.tapAlertButton('Continue'),
      throwsA(isA<PatrolActionException>()),
    );
    expect(server.requests.where((r) => r.$1 == 'tap'), isEmpty);
  });
}
