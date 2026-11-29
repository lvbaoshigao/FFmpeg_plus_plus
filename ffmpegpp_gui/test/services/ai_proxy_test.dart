import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/services/ai_stream_client.dart';
import 'package:flutter_ai_sdk/flutter_ai_sdk.dart' as ai;
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final streaming in [true, false]) {
    test(
      '${streaming ? 'streaming chat' : 'non-streaming title'} uses the selected HTTP proxy',
      () async {
        final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final received = Completer<(Uri, Map, String?)>();
        final subscription = proxy.listen((request) async {
          final body =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          received.complete((
            request.uri,
            body,
            request.headers.value(HttpHeaders.authorizationHeader),
          ));
          if (streaming) {
            request.response.headers.contentType = ContentType(
              'text',
              'event-stream',
            );
            request.response.write('data: [DONE]\n\n');
          } else {
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode({'title': 'Through proxy'}));
          }
          await request.response.close();
        });
        final client = RobustAiHttpClient(
          const ai.AIConfig(
            apiKey: 'proxy-test',
            headers: {'AUTHORIZATION': 'Basic custom'},
          ),
          proxyUrl: 'http://127.0.0.1:${proxy.port}',
          connectTimeout: const Duration(seconds: 2),
        );
        try {
          const endpoint = 'http://unresolvable-ai.invalid/v1/chat/completions';
          final body = {
            'model': 'model-a',
            'messages': [
              {'role': 'user', 'content': 'hello'},
            ],
          };
          if (streaming) {
            expect(await client.postStream(endpoint, body: body).toList(), [
              'data: [DONE]',
            ]);
          } else {
            expect((await client.post(endpoint, body: body)).data, {
              'title': 'Through proxy',
            });
          }
          final request = await received.future;
          expect(request.$1.toString(), endpoint);
          expect(request.$2, body);
          expect(request.$3, 'Basic custom');
        } finally {
          client.dispose();
          await subscription.cancel();
          await proxy.close(force: true);
        }
      },
    );
  }

  test('a blank proxy preserves direct HTTP requests', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      await request.drain<void>();
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
      );
      request.response.write('data: [DONE]\n\n');
      await request.response.close();
    });
    final client = RobustAiHttpClient(
      const ai.AIConfig(apiKey: 'direct'),
      proxyUrl: '  ',
    );
    try {
      expect(
        await client
            .postStream(
              'http://127.0.0.1:${server.port}/chat',
              body: {'model': 'test'},
            )
            .toList(),
        ['data: [DONE]'],
      );
    } finally {
      client.dispose();
      await subscription.cancel();
      await server.close(force: true);
    }
  });
}
