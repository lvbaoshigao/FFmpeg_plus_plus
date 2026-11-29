import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/services/ai_stream_client.dart';
import 'package:flutter_ai_sdk/flutter_ai_sdk.dart' as ai;
import 'package:flutter_test/flutter_test.dart';

Future<Map<String, String>> _requestHeaders({
  Map<String, String>? custom,
  Map<String, String>? perRequest,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final received = Completer<Map<String, String>>();
  final subscription = server.listen((request) async {
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(','));
    received.complete(headers);
    await request.drain<void>();
    request.response.headers.contentType = ContentType('text', 'event-stream');
    request.response.write('data: [DONE]\n\n');
    await request.response.close();
  });
  final client = RobustAiHttpClient(
    ai.AIConfig(apiKey: 'fallback-key', headers: custom),
  );
  try {
    await client
        .postStream(
          'http://127.0.0.1:${server.port}/chat',
          body: {'model': 'test'},
          headers: perRequest,
        )
        .drain<void>();
    return await received.future;
  } finally {
    client.dispose();
    await subscription.cancel();
    await server.close(force: true);
  }
}

void main() {
  for (final name in ['authorization', 'AUTHORIZATION', 'Authorization']) {
    test('preserves custom $name instead of injecting fallback auth', () async {
      final headers = await _requestHeaders(custom: {name: 'Basic custom'});
      expect(headers['authorization'], 'Basic custom');
    });
  }

  for (final name in ['x-api-key', 'X-Api-Key', 'X-API-KEY']) {
    test('custom $name suppresses default Bearer auth', () async {
      final headers = await _requestHeaders(custom: {name: 'custom-key'});
      expect(headers['x-api-key'], 'custom-key');
      expect(headers.containsKey('authorization'), isFalse);
    });
  }

  test(
    'single-request auth overrides configured auth case-insensitively',
    () async {
      final headers = await _requestHeaders(
        custom: {'AUTHORIZATION': 'Basic configured'},
        perRequest: {'authorization': 'Basic request'},
      );
      expect(headers['authorization'], 'Basic request');
    },
  );

  test('injects default Bearer auth when no custom auth exists', () async {
    final headers = await _requestHeaders();
    expect(headers['authorization'], 'Bearer fallback-key');
  });
}
