import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// POC: true when the test bundle is built for droidsim (`--dart-define=PATROL_DROIDSIM=true`).
const isDroidsimPoc = bool.fromEnvironment('PATROL_DROIDSIM');

/// The client for Dart to native requests: plain HTTP, or [DroidsimPocClient] on droidsim.
http.Client createNativeHttpClient() =>
    isDroidsimPoc ? DroidsimPocClient() : http.Client();

/// POC: sends native automator requests over the plugin channel instead of a socket.
class DroidsimPocClient extends http.BaseClient {
  static const _channel = 'pl.leancode.patrol/main';
  static const _codec = StandardMethodCodec();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = await request.finalize().bytesToString();
    final reply = Completer<ByteData?>();
    // Not MethodChannel: the first request is sent before the binding exists.
    ui.PlatformDispatcher.instance.sendPlatformMessage(
      _channel,
      _codec.encodeMethodCall(
        MethodCall('request', {'path': request.url.path, 'body': body}),
      ),
      reply.complete,
    );
    final data = await reply.future;
    if (data == null) {
      throw MissingPluginException('No Patrol plugin handler for $_channel');
    }
    final result = _codec.decodeEnvelope(data) as Map<Object?, Object?>;
    final bytes = utf8.encode(result['body']! as String);
    return http.StreamedResponse(
      Stream.value(bytes),
      result['status']! as int,
      contentLength: bytes.length,
      request: request,
    );
  }
}
