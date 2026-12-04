import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/services/ai_stream_client.dart';
import 'package:flutter_ai_sdk/flutter_ai_sdk.dart' as ai;
import 'package:flutter_test/flutter_test.dart';

String _event(Map<String, dynamic> value) =>
    '${const JsonEncoder.withIndent('  ').convert(value).split('\n').map((line) => 'data: $line').join('\r\n')}\r\n\r\n';

Future<List<ai.StreamChunk>> _decode(
  String body,
  AiStreamDecoder decoder, {
  int chunkBytes = 7,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final client = RobustAiHttpClient(const ai.AIConfig(apiKey: 'test'));
  final requests = server.listen((request) async {
    await request.drain<void>();
    request.response.headers.contentType = ContentType('text', 'event-stream');
    final bytes = utf8.encode(body);
    // Cut across UTF-8 sequences and CRLF boundaries in real HTTP chunks.
    for (var offset = 0; offset < bytes.length; offset += chunkBytes) {
      request.response.add(
        bytes.sublist(offset, (offset + chunkBytes).clamp(0, bytes.length)),
      );
      await request.response.flush();
    }
    await request.response.close();
  });
  try {
    return await decodeAiLineStream(
      open: () => client.postStream(
        'http://127.0.0.1:${server.port}/chat',
        body: {'model': 'test'},
      ),
      decoder: decoder,
    ).toList().timeout(const Duration(seconds: 5));
  } finally {
    client.dispose();
    await requests.cancel();
    await server.close(force: true);
  }
}

Future<void> _rejectUnfinishedLine(List<int> chunk) async {
  const limit = 4 * 1024 * 1024;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final releaseResponse = Completer<void>();
  var serverClosedResponse = false;
  var sentBytes = 0;
  final requests = server.listen((request) async {
    await request.drain<void>();
    request.response.headers.contentType = ContentType('text', 'event-stream');
    try {
      request.response.write('data: ');
      sentBytes += 6;
      while (sentBytes <= limit + 64 * 1024) {
        request.response.add(chunk);
        sentBytes += chunk.length;
        await request.response.flush();
      }
    } catch (_) {
      // Rejection can close the peer while the producer is still flushing.
    }
    await releaseResponse.future;
    serverClosedResponse = true;
    try {
      await request.response.close();
    } catch (_) {}
  });
  final client = RobustAiHttpClient(
    const ai.AIConfig(apiKey: 'test'),
    idleTimeout: const Duration(seconds: 30),
  );
  try {
    await expectLater(
      client
          .postStream('http://127.0.0.1:${server.port}/chat', body: {})
          .drain<void>()
          .timeout(const Duration(seconds: 5)),
      throwsA(
        isA<ai.AIInvalidRequestError>().having(
          (error) => error.code,
          'code',
          'response_too_large',
        ),
      ),
    );
    expect(sentBytes, greaterThan(limit));
    expect(
      serverClosedResponse,
      isFalse,
      reason: 'the unfinished line must fail before EOF or the idle timeout',
    );
  } finally {
    client.dispose();
    releaseResponse.complete();
    await requests.cancel();
    await server.close(force: true);
  }
}

void main() {
  test(
    'an oversized ASCII line is rejected while the server stays open',
    () async {
      await _rejectUnfinishedLine(List<int>.filled(64 * 1024, 0x61));
    },
  );

  test(
    'an unfinished UTF-8 line is limited by bytes before decoding',
    () async {
      await _rejectUnfinishedLine(
        utf8.encode(List.filled(16 * 1024, '你').join()),
      );
    },
  );

  for (final delimiter in ['\n', '\r', '\r\n']) {
    test(
      'the line budget resets on ${jsonEncode(delimiter)} across a long conversation',
      () async {
        const contentLength = 128 * 1024;
        const eventCount = 34;
        final content = List.filled(contentLength, 'x').join();
        final event =
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': content},
                },
              ],
            })}$delimiter$delimiter';
        final body =
            List.filled(eventCount, event).join() +
            'data: [DONE]$delimiter$delimiter';
        expect(utf8.encode(body).length, greaterThan(4 * 1024 * 1024));
        final chunks = await _decode(
          body,
          OpenAiStreamDecoder(),
          chunkBytes: 64 * 1024,
        );
        final length = chunks
            .where((chunk) => chunk.isDelta)
            .fold<int>(0, (length, chunk) => length + chunk.delta!.length);
        expect(length, contentLength * eventCount);
        expect(chunks.last.metadata?[AiStreamMeta.terminated], isTrue);
      },
    );
  }

  test('byte-by-byte UTF-8 and CRLF boundaries retain SSE content', () async {
    final chunks = await _decode(
      _event({
            'choices': [
              {
                'delta': {'content': '你好'},
              },
            ],
          }) +
          'data: [DONE]\r\n\r\n',
      OpenAiStreamDecoder(),
      chunkBytes: 1,
    );
    expect(chunks.where((chunk) => chunk.isDelta).single.delta, '你好');
  });

  test(
    'OpenAI multiline SSE preserves text and complete tool arguments',
    () async {
      final body =
          ': keepalive\r\nid: event-1\r\nevent: message\r\n' +
          _event({
            'choices': [
              {
                'delta': {
                  'content': '你好',
                  'tool_calls': [
                    {
                      'index': 0,
                      'id': 'call-1',
                      'function': {
                        'name': 'list_nodes',
                        'arguments': '{"limit":2}',
                      },
                    },
                  ],
                },
                'finish_reason': 'tool_calls',
              },
            ],
          }) +
          'data: [DONE]\r\n\r\n';
      final chunks = await _decode(body, OpenAiStreamDecoder());
      expect(
        chunks
            .where((chunk) => chunk.isDelta)
            .map((chunk) => chunk.delta)
            .join(),
        '你好',
      );
      final calls = chunks
          .map((chunk) => chunk.toolCallDelta)
          .whereType<ai.ToolCallContent>();
      expect(calls, hasLength(1));
      expect(calls.single.name, 'list_nodes');
      expect(calls.single.arguments, {'limit': 2});
      expect(chunks.last.metadata?[AiStreamMeta.terminated], isTrue);
    },
  );

  test('Anthropic multiline SSE retains separate events', () async {
    final body =
        _event({
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'text_delta', 'text': 'first'},
        }) +
        _event({
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'text_delta', 'text': ' second'},
        }) +
        _event({'type': 'message_stop'});
    final chunks = await _decode(body, AnthropicStreamDecoder());
    expect(
      chunks.where((chunk) => chunk.isDelta).map((chunk) => chunk.delta).join(),
      'first second',
    );
    expect(chunks.last.metadata?[AiStreamMeta.terminated], isTrue);
  });

  test('an endpoint omitting its final empty line remains compatible', () async {
    final chunks = await _decode(
      'data: {"choices":[{"delta":{"content":"EOF"},"finish_reason":"stop"}]}',
      OpenAiStreamDecoder(),
    );
    expect(chunks.where((chunk) => chunk.isDelta).single.delta, 'EOF');
    expect(chunks.last.finishReason, ai.FinishReason.stop);
  });

  test('ordinary JSON response fallback remains compatible', () async {
    final chunks = await _decode(
      const JsonEncoder.withIndent('  ').convert({
        'choices': [
          {
            'message': {'content': 'plain'},
            'finish_reason': 'stop',
          },
        ],
      }),
      OpenAiStreamDecoder(),
    );
    expect(chunks.where((chunk) => chunk.isDelta).single.delta, 'plain');
  });
}
