import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

@internal
class DeviceTestSession {
  DeviceTestSession(this._test);

  final String _test;
  static const _channel = MethodChannel('pl.leancode.patrol/main');
  String? _endpoint;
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
    final endpoint = _endpoint ??=
        await _channel.invokeMethod<String>('deviceTestEndpoint') ?? '';
    if (endpoint.isEmpty) {
      throw StateError(
        'Run named-device tests with patrol test --devices '
        'deviceA=<android-id>,deviceB=<android-id>.',
      );
    }
    final client = http.Client();
    try {
      final response = await client
          .post(
            Uri.parse(endpoint),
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
