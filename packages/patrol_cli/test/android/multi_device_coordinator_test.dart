import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:patrol_cli/src/android/multi_device_coordinator.dart';
import 'package:test/test.dart';

void main() {
  late MultiDeviceCoordinator coordinator;

  setUp(() async {
    coordinator = await MultiDeviceCoordinator.start(['A', 'B']);
    addTearDown(coordinator.close);
  });

  Future<http.Response> step(
    String sender, {
    String target = 'A',
    String phase = 'before',
  }) {
    final uri = Uri.parse(
      coordinator.endpoint,
    ).replace(port: coordinator.portFor(sender));
    return http.post(uri, body: jsonEncode(['example', 0, target, phase]));
  }

  test('only the addressed device may execute a step', () async {
    final responses = await Future.wait([step('A'), step('B')]);
    expect(responses.map((response) => response.statusCode), [200, 200]);
    expect(responses.map((response) => response.body), ['1', '0']);

    final after = await Future.wait([
      step('B', phase: 'after'),
      step('A', phase: 'after'),
    ]);
    expect(after.map((response) => response.statusCode), [200, 200]);
  });

  test('both devices fail when they reach different steps', () async {
    final responses = await Future.wait([step('A'), step('B', target: 'B')]);
    expect(responses.map((response) => response.statusCode), [409, 409]);
    expect(await coordinator.aborted, contains('while waiting for'));
  });

  test('a device cannot wait for another device that already exited', () async {
    coordinator.finished('A');
    final response = await step('B');
    expect(response.statusCode, 409);
    expect(response.body, contains('A exited before'));
  });
}
