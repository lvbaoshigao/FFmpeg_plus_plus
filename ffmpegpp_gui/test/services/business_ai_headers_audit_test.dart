import 'dart:io';

import 'package:ffmpegpp_gui/services/ai_stream_client.dart';
import 'package:flutter_ai_sdk/flutter_ai_sdk.dart' as ai;
import 'package:flutter_test/flutter_test.dart';

Future<Map<String, String>> _headers(Map<String, String> custom) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final received = <String, String>{};
  final subscription = server.listen((request) async {
    request.headers.forEach(
      (name, values) => received[name] = values.join(','),
    );
    await request.drain<void>();
    request.response.headers.contentType = ContentType.json;
    request.response.write('{}');
    await request.response.close();
  });
  final client = RobustAiHttpClient(
    ai.AIConfig(apiKey: 'fallback', headers: custom),
    proxyUrl: '',
  );
  try {
    await client.post(
      'http://127.0.0.1:${server.port}/chat',
      body: {'model': 'test'},
    );
    return received;
  } finally {
    client.dispose();
    await subscription.cancel();
    await server.close(force: true);
  }
}

void main() {
  for (final name in ['authorization', 'AUTHORIZATION', 'Authorization']) {
    test(
      'direct non-streaming $name is not replaced with a fallback key',
      () async {
        expect(
          (await _headers({name: 'Basic custom'}))['authorization'],
          'Basic custom',
        );
      },
    );
  }
  for (final name in ['x-api-key', 'X-Api-Key', 'X-API-KEY']) {
    test(
      'direct non-streaming $name suppresses fallback Bearer auth',
      () async {
        final received = await _headers({name: 'custom'});
        expect(received['x-api-key'], 'custom');
        expect(received, isNot(contains('authorization')));
      },
    );
  }
  test(
    'direct non-streaming requests still use the configured default key',
    () async {
      expect((await _headers({}))['authorization'], 'Bearer fallback');
    },
  );
}
