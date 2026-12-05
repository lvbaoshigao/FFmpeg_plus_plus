import 'dart:async';
import 'dart:convert';

import 'package:ffmpegpp_gui/services/ai_stream_client.dart';
import 'package:flutter_ai_sdk/flutter_ai_sdk.dart' as ai;
import 'package:flutter_test/flutter_test.dart';

String _event(Map<String, dynamic> value) => 'data: ${jsonEncode(value)}';

String _openAiDelta(Map<String, dynamic> delta) => _event({
  'choices': [
    {'delta': delta},
  ],
});

String _start(
  bool anthropic,
  int index, {
  String? id,
  String name = 'apply_graph',
  Map<String, dynamic> input = const {},
}) => anthropic
    ? _event({
        'type': 'content_block_start',
        'index': index,
        'content_block': {
          'type': 'tool_use',
          'id': id ?? 'call-$index',
          'name': name,
          'input': input,
        },
      })
    : _openAiDelta({
        'tool_calls': [
          {
            'index': index,
            'id': id ?? 'call-$index',
            'function': {'name': name},
          },
        ],
      });

String _arguments(bool anthropic, int index, String partial) => anthropic
    ? _event({
        'type': 'content_block_delta',
        'index': index,
        'delta': {'type': 'input_json_delta', 'partial_json': partial},
      })
    : _openAiDelta({
        'tool_calls': [
          {
            'index': index,
            'function': {'arguments': partial},
          },
        ],
      });

Matcher get _sizeError => isA<ai.AIInvalidRequestError>().having(
  (error) => error.code,
  'code',
  'response_too_large',
);

Future<void> _expectRejected(
  AiStreamDecoder decoder,
  Iterable<String> lines,
) async {
  final cancelled = Completer<void>();
  final done = Completer<void>();
  final source = StreamController<String>(onCancel: cancelled.complete);
  final errors = <Object>[];
  var executableCalls = 0;
  var finishedChunks = 0;
  final subscription =
      decodeAiLineStream(open: () => source.stream, decoder: decoder).listen(
        (chunk) {
          if (chunk.toolCallDelta != null) executableCalls++;
          if (chunk.type == ai.StreamEventType.done) finishedChunks++;
        },
        onError: errors.add,
        onDone: done.complete,
      );
  try {
    for (final line in lines) {
      if (done.isCompleted) break;
      source.add(line);
      // Keep the producer bounded and leave the source open: rejection must
      // cancel it without waiting for EOF, idle timeout, or a terminator.
      await Future<void>.delayed(Duration.zero);
    }
    await done.future.timeout(const Duration(seconds: 2));
    await cancelled.future.timeout(const Duration(seconds: 2));
    expect(errors, [_sizeError]);
    expect(executableCalls, 0);
    expect(finishedChunks, 0);
    // An already complete prefix must not be publishable after a later limit
    // failure, even if a direct decoder consumer tries to finalize it.
    expect(decoder.close, throwsA(_sizeError));
  } finally {
    await subscription.cancel();
    await source.close();
  }
}

List<ai.ToolCallContent> _calls(Iterable<ai.StreamChunk> chunks) => chunks
    .map((chunk) => chunk.toolCallDelta)
    .whereType<ai.ToolCallContent>()
    .toList();

void main() {
  for (final anthropic in [false, true]) {
    final protocol = anthropic ? 'Anthropic' : 'OpenAI';
    AiStreamDecoder decoder() =>
        anthropic ? AnthropicStreamDecoder() : OpenAiStreamDecoder();

    test(
      '$protocol rejects fragmented tool arguments and cancels upstream',
      () async {
        final fragment = 'x' * (64 * 1024);
        Iterable<String> lines() sync* {
          yield _start(anthropic, 0);
          yield _arguments(anthropic, 0, '{}');
          yield _start(anthropic, 1);
          for (
            var size = 0;
            size <= AiStreamDecoder.maxToolArgumentChars;
            size += fragment.length
          ) {
            yield _arguments(anthropic, 1, fragment);
          }
        }

        await _expectRejected(decoder(), lines());
      },
    );

    test('$protocol bounds aggregate arguments across parallel calls', () async {
      final fragment = 'x' * (64 * 1024);
      Iterable<String> lines() sync* {
        for (var index = 0; index < 3; index++) {
          yield _start(anthropic, index);
          // Each call stays below its own limit; their combined data does not.
          for (
            var size = 0;
            size < 3 * AiStreamDecoder.maxToolArgumentChars ~/ 4;
            size += fragment.length
          ) {
            yield _arguments(anthropic, index, fragment);
          }
        }
      }

      await _expectRejected(decoder(), lines());
    });

    for (final reuseIndex in [false, true]) {
      test(
        '$protocol bounds call starts with ${reuseIndex ? 'reused' : 'unique'} indices',
        () async {
          Iterable<String> lines() sync* {
            for (
              var index = 0;
              index <= AiStreamDecoder.maxToolCalls;
              index++
            ) {
              yield _start(
                anthropic,
                reuseIndex ? 0 : index,
                id: 'call-$index',
              );
            }
          }

          await _expectRejected(decoder(), lines());
        },
      );
    }

    for (final field in ['id', 'name']) {
      test(
        '$protocol includes retained tool $field in the aggregate budget',
        () async {
          final metadata = 'm' * (128 * 1024);
          Iterable<String> lines() sync* {
            final count =
                AiStreamDecoder.maxRetainedToolChars ~/ metadata.length;
            for (var index = 0; index <= count; index++) {
              yield _start(
                anthropic,
                index,
                id: field == 'id' ? metadata : 'call-$index',
                name: field == 'name' ? metadata : 'apply_graph',
              );
            }
          }

          await _expectRejected(decoder(), lines());
        },
      );
    }

    test(
      '$protocol accepts fragmented arguments exactly at the per-call limit',
      () {
        final stream = decoder();
        const prefix = '{"value":"';
        const suffix = '"}';
        const valueLength =
            AiStreamDecoder.maxToolArgumentChars -
            prefix.length -
            suffix.length;
        final arguments = '$prefix${'x' * valueLength}$suffix';
        stream.add(_start(anthropic, 0));
        for (var offset = 0; offset < arguments.length; offset += 64 * 1024) {
          stream.add(
            _arguments(
              anthropic,
              0,
              arguments.substring(
                offset,
                (offset + 64 * 1024).clamp(0, arguments.length),
              ),
            ),
          );
        }
        final calls = _calls(stream.close());
        expect(calls, hasLength(1));
        expect(calls.single.arguments['value'], hasLength(valueLength));
      },
    );

    test('$protocol preserves interleaved parallel tool calls', () {
      final stream = decoder();
      final progress = <ai.StreamChunk>[
        ...stream.add(_start(anthropic, 0, name: 'first')),
        ...stream.add(_start(anthropic, 1, name: 'second')),
        ...stream.add(_arguments(anthropic, 1, '{"value":')),
        ...stream.add(_arguments(anthropic, 0, '{"label":"你好"}')),
        ...stream.add(_arguments(anthropic, 1, '2}')),
      ];
      expect(_calls(progress), isEmpty);
      final calls = _calls(stream.close());
      expect(calls.map((call) => call.id), ['call-0', 'call-1']);
      expect(calls.map((call) => call.name), ['first', 'second']);
      expect(calls.map((call) => call.arguments), [
        {'label': '你好'},
        {'value': 2},
      ]);
    });

    test('$protocol preserves long ordinary text and thinking streams', () {
      final stream = decoder();
      final fragment = 'x' * (64 * 1024);
      final text = anthropic
          ? _event({
              'type': 'content_block_delta',
              'index': 0,
              'delta': {'type': 'text_delta', 'text': fragment},
            })
          : _openAiDelta({'content': fragment});
      final thinking = anthropic
          ? _event({
              'type': 'content_block_delta',
              'index': 1,
              'delta': {'type': 'thinking_delta', 'thinking': fragment},
            })
          : _openAiDelta({'reasoning_content': fragment});
      var received = 0;
      final count = AiStreamDecoder.maxRetainedToolChars ~/ fragment.length + 1;
      for (var index = 0; index < count; index++) {
        final chunks = [...stream.add(text), ...stream.add(thinking)];
        expect(chunks, hasLength(2));
        expect(_calls(chunks), isEmpty);
        received += fragment.length;
      }
      expect(received, greaterThan(AiStreamDecoder.maxRetainedToolChars));
      expect(stream.close().last.type, ai.StreamEventType.done);
    });

    test('$protocol preserves nonstream tool response fallback', () {
      final stream = decoder();
      stream.add(
        jsonEncode(
          anthropic
              ? {
                  'type': 'message',
                  'content': [
                    {
                      'type': 'tool_use',
                      'id': 'preset',
                      'name': 'apply_graph',
                      'input': {
                        'nodes': [
                          {'id': 'one'},
                        ],
                      },
                    },
                  ],
                  'stop_reason': 'tool_use',
                }
              : {
                  'choices': [
                    {
                      'message': {
                        'tool_calls': [
                          {
                            'id': 'preset',
                            'function': {
                              'name': 'apply_graph',
                              'arguments': '{"nodes":[{"id":"one"}]}',
                            },
                          },
                        ],
                      },
                      'finish_reason': 'tool_calls',
                    },
                  ],
                },
        ),
      );
      final calls = _calls(stream.close());
      expect(calls, hasLength(1));
      expect(calls.single.id, 'preset');
      expect(calls.single.arguments, {
        'nodes': [
          {'id': 'one'},
        ],
      });
    });
  }

  test(
    'Anthropic preset inputs and deltas share the per-call budget',
    () async {
      final preset = {'value': 'x' * (2 * 1024 * 1024)};
      final fragment = 'y' * (64 * 1024);
      Iterable<String> lines() sync* {
        yield _start(true, 0, input: preset);
        for (var size = 0; size <= 2 * 1024 * 1024; size += fragment.length) {
          yield _arguments(true, 0, fragment);
        }
      }

      await _expectRejected(AnthropicStreamDecoder(), lines());
    },
  );

  test(
    'Anthropic replacing preset inputs cannot reset the aggregate budget',
    () async {
      final preset = {'value': 'x' * (2 * 1024 * 1024)};
      Iterable<String> lines() sync* {
        for (var index = 0; index < 5; index++) {
          yield _start(true, 0, id: 'replacement-$index', input: preset);
        }
      }

      await _expectRejected(AnthropicStreamDecoder(), lines());
    },
  );

  test('OpenAI keeps legacy function-call argument fragments compatible', () {
    final stream = OpenAiStreamDecoder();
    stream.add(
      _openAiDelta({
        'function_call': {'name': 'list_nodes', 'arguments': '{"limit":'},
      }),
    );
    stream.add(
      _openAiDelta({
        'function_call': {'arguments': '2}'},
      }),
    );
    final calls = _calls(stream.close());
    expect(calls, hasLength(1));
    expect(calls.single.name, 'list_nodes');
    expect(calls.single.arguments, {'limit': 2});
  });

  test('OpenAI keeps parallel calls reusing index zero compatible', () {
    final stream = OpenAiStreamDecoder();
    stream.add(_start(false, 0, id: 'first'));
    stream.add(_arguments(false, 0, '{"value":1}'));
    stream.add(_start(false, 0, id: 'second'));
    stream.add(_arguments(false, 0, '{"value":2}'));
    final calls = _calls(stream.close());
    expect(calls.map((call) => call.id), ['first', 'second']);
    expect(calls.map((call) => call.arguments), [
      {'value': 1},
      {'value': 2},
    ]);
  });
}
