import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

@internal
class DeviceTestSession {
  DeviceTestSession(this._test);

  final String _test;
  static const _endpoint = String.fromEnvironment(
    'PATROL_DEVICE_TEST_ENDPOINT',
  );
  var _index = 0;
  var _running = false;

  Future<void> run(String target, FutureOr<void> Function() action) async {
    if (_running) {
      throw StateError('Await each device step before starting the next.');
    }
    _running = true;
    try {
      if (await _arrive(target, 'before')) {
        await action();
      }
      await _arrive(target, 'after');
      _index++;
    } finally {
      _running = false;
    }
  }

  Future<void> finish() async {
    if (_running) {
      throw StateError(
        'Await each device step before returning from patrolTest.',
      );
    }
    await _arrive('', 'finish');
  }

  Future<bool> _arrive(String target, String phase) async {
    if (_endpoint.isEmpty) {
      throw StateError(
        'Run named-device tests with patrol test --devices '
        'deviceA=<android-id>,deviceB=<android-id>.',
      );
    }
    final client = http.Client();
    try {
      final response = await client
          .post(
            Uri.parse(_endpoint),
            body: jsonEncode([_test, _index, target, phase]),
          )
          .timeout(const Duration(minutes: 3));
      if (response.statusCode != 200) {
        throw StateError('Could not synchronize device step: ${response.body}');
      }
      return response.body == '1';
    } finally {
      client.close();
    }
  }
}
