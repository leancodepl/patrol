import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:uuid/uuid.dart';

typedef _Step = ({String test, int index, String target, String phase});

/// Releases each test step once all devices have reached it. Each device has
/// its own listener so the connection identifies the sender.
class MultiDeviceCoordinator {
  MultiDeviceCoordinator._(this._servers);

  static Future<MultiDeviceCoordinator> start(Iterable<String> names) async {
    final servers = <String, HttpServer>{};
    try {
      for (final name in names) {
        servers[name] = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      }
      final coordinator = MultiDeviceCoordinator._(servers);
      for (final entry in servers.entries) {
        entry.value.listen(
          (request) => coordinator._handle(entry.key, request),
        );
      }
      return coordinator;
    } on Object {
      await Future.wait(
        servers.values.map((server) => server.close(force: true)),
      );
      rethrow;
    }
  }

  final Map<String, HttpServer> _servers;
  final _path = '/${const Uuid().v4()}';
  final _abort = Completer<String>();
  final _finished = <String>{};
  ({_Step step, Set<String> arrived, Completer<void> released, Timer timer})?
  _round;
  String? _failure;

  int get devicePort => _servers.values.first.port;
  String get endpoint => 'http://127.0.0.1:$devicePort$_path';
  int portFor(String name) => _servers[name]!.port;
  Future<String> get aborted => _abort.future;
  String? get failure => _failure;

  void abort(String message) {
    if (_failure != null) {
      return;
    }
    _failure = message;
    _abort.complete(message);
    _releaseRound();
  }

  void finished(String name) {
    _finished.add(name);
    final round = _round;
    if (round != null && !round.arrived.contains(name)) {
      abort('$name exited while waiting for ${round.step}.');
    }
  }

  void _releaseRound() {
    final round = _round;
    if (round == null) {
      return;
    }
    _round = null;
    round.timer.cancel();
    round.released.complete();
  }

  Future<void> close() async {
    abort('Device test coordinator closed.');
    await Future.wait(
      _servers.values.map((server) => server.close(force: true)),
    );
  }

  Future<void> _handle(String sender, HttpRequest request) async {
    final response = request.response;
    try {
      if (request.method != 'POST' || request.uri.path != _path) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final body = jsonDecode(await utf8.decoder.bind(request).join());
      if (body case [
        final String test,
        final int index,
        final String target,
        final String phase,
      ]) {
        await _arrive(sender, (
          test: test,
          index: index,
          target: target,
          phase: phase,
        ));
        if (_failure case final failure?) {
          response
            ..statusCode = HttpStatus.conflict
            ..write(failure);
        } else {
          response.write(sender == target ? '1' : '0');
        }
      } else {
        response.statusCode = HttpStatus.badRequest;
      }
    } on Object {
      response.statusCode = HttpStatus.badRequest;
    } finally {
      try {
        await response.close();
      } on IOException {
        // The instrumentation may already have exited after a peer failed.
      }
    }
  }

  Future<void> _arrive(String sender, _Step step) async {
    if (_failure != null) {
      return;
    }
    if (step.phase != 'finish' && !_servers.containsKey(step.target)) {
      abort(
        'Unknown device "${step.target}". Available devices: ${_servers.keys.join(', ')}.',
      );
      return;
    }
    if (_finished.isNotEmpty) {
      abort('${_finished.join(', ')} exited before $step.');
      return;
    }

    final round = _round ??= (
      step: step,
      arrived: <String>{},
      released: Completer<void>(),
      timer: Timer(const Duration(minutes: 2), () {
        abort('Timed out waiting for all devices at $step.');
      }),
    );
    if (step != round.step || !round.arrived.add(sender)) {
      abort('$sender reached $step while waiting for ${round.step}.');
    } else if (round.arrived.length == _servers.length) {
      _releaseRound();
    }
    await round.released.future;
  }
}
