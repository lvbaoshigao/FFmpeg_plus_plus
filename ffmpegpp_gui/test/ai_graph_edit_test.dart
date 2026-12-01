import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/ai_graph_edit.dart';
import 'package:ffmpegpp_gui/services/ai_stream_client.dart';
import 'package:flutter_ai_sdk/flutter_ai_sdk.dart' as ai;
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<PipelineNode> nodes;
  late List<PipelineConnection> connections;
  setUp(() {
    nodes = [
      PipelineNode(
        id: 'source',
        type: PipelineStepType.start,
        params: {'file_media_type': 'video'},
      ),
      PipelineNode(id: 'output', type: PipelineStepType.output),
    ];
    connections = [
      PipelineConnection(id: 'old', fromNodeId: 'source', toNodeId: 'output'),
    ];
  });
  test(
    'batch inserts dependent nodes with real IDs and preserves source draft',
    () {
      var id = 0;
      final batch = AiGraphEditBatch.prepare(
        nodes: nodes,
        connections: connections,
        createId: () => 'generated-${id++}',
        operations: [
          {
            'action': 'add_node',
            'arguments': [
              'mediaCompress',
              3150,
              3000,
              {'media_type': 'video', 'level': 'strong'},
            ],
            'ref': 'smaller',
          },
          {
            'action': 'add_node',
            'arguments': ['subtitle', 3400, 3000],
            'ref': 'titles',
          },
          {
            'action': 'disconnect_nodes',
            'arguments': ['old'],
          },
          {
            'action': 'connect_nodes',
            'arguments': ['source', r'$smaller'],
          },
          {
            'action': 'connect_nodes',
            'arguments': [r'$smaller', r'$titles'],
          },
          {
            'action': 'connect_nodes',
            'arguments': [r'$titles', 'output'],
          },
          {
            'action': 'rename_node',
            'arguments': [r'$smaller', 'Small file'],
          },
        ],
      );
      expect(nodes.length, 2);
      expect(connections.single.id, 'old');
      expect(batch.nodes.length, 4);
      expect(batch.connections.length, 3);
      expect(batch.references, {
        'smaller': 'generated-0',
        'titles': 'generated-1',
      });
      expect(batch.nodes[2].params['node_name'], 'Small file');
      expect(batch.results[3]['connection_id'], 'generated-2');
    },
  );
  test(
    'failure rolls back nested parameter changes and earlier operations',
    () {
      nodes.first.params['nested'] = {
        'items': [1, 2],
      };
      expect(
        () => AiGraphEditBatch.prepare(
          nodes: nodes,
          connections: connections,
          operations: [
            {
              'action': 'modify_node',
              'arguments': [
                'source',
                {
                  'nested': {
                    'items': [9],
                  },
                },
              ],
            },
            {
              'action': 'add_node',
              'arguments': ['clip'],
              'ref': 'clip',
            },
            {
              'action': 'connect_nodes',
              'arguments': [r'$missing', 'output'],
            },
          ],
        ),
        throwsFormatException,
      );
      expect(nodes.first.params['nested'], {
        'items': [1, 2],
      });
      expect(nodes.length, 2);
      expect(connections.single.id, 'old');
    },
  );
  test('new nodes and gates accept explicit empty default parameters', () {
    final batch = AiGraphEditBatch.prepare(
      nodes: nodes,
      connections: connections,
      operations: [
        {
          'action': 'add_node',
          'arguments': ['clip', 3150, 3000, <String, dynamic>{}],
        },
        {
          'action': 'add_gate',
          'arguments': ['const1', 3150, 3200, '{}'],
        },
      ],
    );
    expect(batch.nodes.length, 4);
    expect(batch.nodes[2].params, isEmpty);
    expect(batch.nodes[3].params, isEmpty);
    expect(nodes.length, 2);
  });
  test('disabled nested actions cannot bypass the allowlist', () {
    expect(
      () => AiGraphEditBatch.prepare(
        nodes: nodes,
        connections: connections,
        isActionEnabled: (action) => action != 'add_node',
        operations: [
          {
            'action': 'add_node',
            'arguments': ['clip'],
          },
        ],
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('disabled'),
        ),
      ),
    );
    expect(nodes.length, 2);
  });
  test(
    'rejects duplicate/forward references, unsupported nodes and invalid compression params',
    () {
      for (final operations in [
        [
          {
            'action': 'add_node',
            'arguments': ['clip'],
            'ref': 'x',
          },
          {
            'action': 'add_node',
            'arguments': ['clip'],
            'ref': 'x',
          },
        ],
        [
          {
            'action': 'connect_nodes',
            'arguments': [r'$later', 'output'],
          },
          {
            'action': 'add_node',
            'arguments': ['clip'],
            'ref': 'later',
          },
        ],
        [
          {
            'action': 'add_node',
            'arguments': ['madeUp'],
          },
        ],
        [
          {
            'action': 'add_node',
            'arguments': [
              'mediaCompress',
              1,
              2,
              {'media_type': 'video', 'level': 'tiny'},
            ],
          },
        ],
        [
          {'action': 'clear_all', 'arguments': []},
        ],
      ]) {
        expect(
          () => AiGraphEditBatch.prepare(
            nodes: nodes,
            connections: connections,
            operations: operations,
          ),
          throwsFormatException,
        );
      }
    },
  );
  test('incompatible media and cycles fail before apply', () {
    expect(
      () => AiGraphEditBatch.prepare(
        nodes: nodes,
        connections: connections,
        operations: [
          {
            'action': 'add_node',
            'arguments': ['audioVolume'],
            'ref': 'audio',
          },
          {
            'action': 'connect_nodes',
            'arguments': ['source', r'$audio'],
          },
        ],
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Incompatible'),
        ),
      ),
    );
    final a = PipelineNode(id: 'a', type: PipelineStepType.clip);
    final b = PipelineNode(id: 'b', type: PipelineStepType.clip);
    expect(
      AiGraphEditBatch.connectionError(
        [a, b],
        [PipelineConnection(id: 'ab', fromNodeId: 'a', toNodeId: 'b')],
        'b',
        'a',
      ),
      contains('cycle'),
    );
  });
  test(
    'control gate links infer control kind; generic media adopts upstream type',
    () {
      final batch = AiGraphEditBatch.prepare(
        nodes: nodes,
        connections: connections,
        operations: [
          {
            'action': 'add_node',
            'arguments': ['mediaCompress'],
            'ref': 'compress',
          },
          {
            'action': 'add_gate',
            'arguments': ['const1'],
            'ref': 'enable',
          },
          {
            'action': 'connect_nodes',
            'arguments': ['source', r'$compress'],
          },
          {
            'action': 'connect_nodes',
            'arguments': [r'$enable', r'$compress'],
          },
        ],
      );
      expect(batch.connections.last.kind, 'control');
      expect(batch.nodes[2].mediaKind, MediaType.video);
      expect(batch.nodes[3].isGate, true);
    },
  );
  test('final parameter edit cannot invalidate a connection silently', () {
    expect(
      () => AiGraphEditBatch.prepare(
        nodes: nodes,
        connections: connections,
        operations: [
          {
            'action': 'add_node',
            'arguments': ['mediaCompress'],
            'ref': 'compress',
          },
          {
            'action': 'connect_nodes',
            'arguments': ['source', r'$compress'],
          },
          {
            'action': 'modify_node',
            'arguments': [
              r'$compress',
              {'media_type': 'audio'},
            ],
          },
        ],
      ),
      throwsFormatException,
    );
  });
  test('unrelated pre-existing invalid edges remain repair warnings', () {
    connections.add(
      PipelineConnection(
        id: 'dangling',
        fromNodeId: 'missing',
        toNodeId: 'output',
      ),
    );
    final batch = AiGraphEditBatch.prepare(
      nodes: nodes,
      connections: connections,
      operations: [
        {
          'action': 'add_node',
          'arguments': ['clip'],
          'ref': 'extra',
        },
      ],
    );
    expect(batch.nodes.length, 3);
    expect(batch.connections.length, 2);
    expect(batch.validationErrors, isNotEmpty);
  });
  test(
    'invalid clip/crf parameters and malformed paths roll back before commit',
    () {
      for (final operation in [
        {
          'action': 'add_node',
          'arguments': [
            'clip',
            1,
            2,
            {'start_time': -1},
          ],
        },
        {
          'action': 'add_node',
          'arguments': [
            'clip',
            1,
            2,
            {'start_time': 5, 'end_time': 2},
          ],
        },
        {
          'action': 'add_node',
          'arguments': [
            'avProcess',
            1,
            2,
            {'crf': 99},
          ],
        },
        {
          'action': 'add_node',
          'arguments': [
            'subtitle',
            1,
            2,
            {'subtitle_file': 'bad' + String.fromCharCode(0) + '.srt'},
          ],
        },
      ]) {
        expect(
          () => AiGraphEditBatch.prepare(
            nodes: nodes,
            connections: connections,
            operations: [operation],
          ),
          throwsFormatException,
        );
      }
      expect(nodes.length, 2);
    },
  );
  test('gate parameters survive typed batch edits and control cycles fail', () {
    final batch = AiGraphEditBatch.prepare(
      nodes: nodes,
      connections: connections,
      operations: [
        {
          'action': 'add_gate',
          'arguments': [
            'time_trigger',
            1,
            2,
            {'tt_start': '09:30', 'tt_date': '2026-12-01'},
          ],
          'ref': 'timer',
        },
        {
          'action': 'set_gate_params',
          'arguments': [
            r'$timer',
            {'tt_end': '10:30'},
          ],
        },
      ],
    );
    expect(batch.nodes.last.gate, LogicGateType.timeTrigger);
    expect(batch.nodes.last.params, {
      'tt_start': '09:30',
      'tt_date': '2026-12-01',
      'tt_end': '10:30',
    });
    expect(
      () => AiGraphEditBatch.prepare(
        nodes: nodes,
        connections: connections,
        operations: [
          {
            'action': 'add_gate',
            'arguments': ['not'],
            'ref': 'a',
          },
          {
            'action': 'add_gate',
            'arguments': ['not'],
            'ref': 'b',
          },
          {
            'action': 'connect_nodes',
            'arguments': [r'$a', r'$b'],
          },
          {
            'action': 'connect_nodes',
            'arguments': [r'$b', r'$a'],
          },
        ],
      ),
      throwsFormatException,
    );
    final a = PipelineNode(id: 'a', type: PipelineStepType.clip);
    final b = PipelineNode(id: 'b', type: PipelineStepType.clip);
    expect(
      AiGraphEditBatch.connectionError(
        [a, b],
        [PipelineConnection(id: 'edge', fromNodeId: 'a', toNodeId: 'b')],
        'b',
        'a',
        kind: 'control',
      ),
      contains('cycle'),
    );
  });
  test(
    'untyped source adopts audio without changing an explicit media choice',
    () {
      nodes.first.params.clear();
      final batch = AiGraphEditBatch.prepare(
        nodes: nodes,
        connections: [],
        operations: [
          {
            'action': 'add_node',
            'arguments': ['audioVolume'],
            'ref': 'audio',
          },
          {
            'action': 'connect_nodes',
            'arguments': ['source', r'$audio'],
          },
        ],
      );
      expect(batch.nodes.first.params['file_media_type'], 'audio');
      expect(nodes.first.params, isEmpty);
    },
  );

  test(
    '34-node mixed media graph continues across 68 operations in two batches',
    () {
      var id = 0;
      final first = <Map<String, dynamic>>[
        {
          'action': 'disconnect_nodes',
          'arguments': ['old'],
        },
        for (var i = 0; i < 22; i++) ...[
          {
            'action': 'add_node',
            'arguments': [
              'clip',
              2900 + (i + 1) * 250,
              3000,
              {'start_time': 0},
            ],
            'ref': 'clip_$i',
          },
          {
            'action': 'connect_nodes',
            'arguments': [
              i == 0 ? 'source' : r'$clip_' + (i - 1).toString(),
              r'$clip_' + i.toString(),
            ],
          },
        ],
        {
          'action': 'connect_nodes',
          'arguments': [r'$clip_21', 'output'],
        },
      ];
      final a = AiGraphEditBatch.prepare(
        nodes: nodes,
        connections: connections,
        createId: () => 'scale-${id++}',
        operations: first,
      );
      final lastEdge = a.connections
          .singleWhere((c) => c.toNodeId == 'output')
          .id;
      final second = <Map<String, dynamic>>[
        {
          'action': 'disconnect_nodes',
          'arguments': [lastEdge],
        },
        {
          'action': 'add_node',
          'arguments': ['extractAudio'],
          'ref': 'extract',
        },
        {
          'action': 'add_node',
          'arguments': ['audioVolume'],
          'ref': 'volume',
        },
        {
          'action': 'add_node',
          'arguments': ['audioSpectrum'],
          'ref': 'spectrum',
        },
        {
          'action': 'add_node',
          'arguments': ['imageScale'],
          'ref': 'scale',
        },
        {
          'action': 'add_node',
          'arguments': ['frame'],
          'ref': 'frame',
        },
        {
          'action': 'add_node',
          'arguments': ['imageCompress'],
          'ref': 'compress',
        },
        {
          'action': 'add_node',
          'arguments': ['imageConvert'],
          'ref': 'convert',
        },
        {
          'action': 'add_node',
          'arguments': ['output'],
          'ref': 'imageOutput',
        },
        {
          'action': 'add_gate',
          'arguments': ['const1'],
          'ref': 'enabled',
        },
        {
          'action': 'add_gate',
          'arguments': ['not'],
          'ref': 'inverted',
        },
        {
          'action': 'connect_nodes',
          'arguments': [a.references['clip_21'], r'$extract'],
        },
        {
          'action': 'connect_nodes',
          'arguments': [r'$extract', r'$volume'],
        },
        {
          'action': 'connect_nodes',
          'arguments': [r'$volume', r'$spectrum'],
        },
        {
          'action': 'connect_nodes',
          'arguments': [r'$spectrum', r'$scale'],
        },
        {
          'action': 'connect_nodes',
          'arguments': [r'$scale', 'output'],
        },
        {
          'action': 'connect_nodes',
          'arguments': ['source', r'$frame'],
        },
        {
          'action': 'connect_nodes',
          'arguments': [r'$frame', r'$compress'],
        },
        {
          'action': 'connect_nodes',
          'arguments': [r'$compress', r'$convert'],
        },
        {
          'action': 'connect_nodes',
          'arguments': [r'$convert', r'$imageOutput'],
        },
        {
          'action': 'connect_nodes',
          'arguments': [r'$enabled', r'$inverted'],
        },
        {
          'action': 'connect_nodes',
          'arguments': [r'$inverted', r'$compress'],
        },
      ];
      expect(first.length + second.length, 68);
      final b = AiGraphEditBatch.prepare(
        nodes: a.nodes,
        connections: a.connections,
        createId: () => 'scale-${id++}',
        operations: second,
      );
      expect(b.nodes.length, 34);
      expect(b.connections.length, 33);
      expect(b.connections.where((c) => c.kind == 'control').length, 2);
      expect(b.validationErrors, isEmpty);
      expect(b.nodes.map((n) => n.id).toSet().length, 34);
      expect(b.nodes.first.id, 'source');
      expect(a.nodes.length, 24);
      expect(nodes.length, 2);
      expect(
        () => AiGraphEditBatch.prepare(
          nodes: nodes,
          connections: connections,
          operations: [...first, ...second],
        ),
        throwsFormatException,
      );
    },
  );

  test('whole tool turns are retained while old turns are trimmed', () {
    final context = UntrimmedAiContext(
      systemPrompt: 'System',
      inputTokenLimit: 180,
    );
    context.addMessage(ai.Message.user('old ' * 250));
    context.addMessage(ai.Message.assistant('Old reply'));
    context.addMessage(ai.Message.user('Latest intent'));
    context.addMessage(
      aiAssistantMessage(
        '',
        toolCalls: [
          ai.ToolCallContent(
            id: 'call',
            name: 'pipeline_tool',
            arguments: {'action': 'list_nodes', 'arguments': []},
          ),
        ],
      ),
    );
    context.addMessage(
      ai.Message.toolResult(
        toolCallId: 'call',
        name: 'pipeline_tool',
        result: 'Actual graph result',
      ),
    );
    final request = context.getMessagesForRequest();
    expect(request.map((m) => m.role), [
      ai.MessageRole.system,
      ai.MessageRole.user,
      ai.MessageRole.assistant,
      ai.MessageRole.tool,
    ]);
    expect(request[1].text, 'Latest intent');
    expect(request[2].toolCalls!.single.id, 'call');
    expect(context.messages.length, 6); // UI/full conversation is untouched.
  });
  test(
    'internal continuation cannot evict the original current user/tool turn',
    () {
      final context = UntrimmedAiContext(
        systemPrompt: 'system',
        inputTokenLimit: 100,
      );
      context.addMessage(ai.Message.user('Original current goal ' * 20));
      context.addMessage(
        aiAssistantMessage(
          '',
          toolCalls: [
            ai.ToolCallContent(
              id: 'call',
              name: 'pipeline_tool',
              arguments: {'action': 'list_nodes'},
            ),
          ],
        ),
      );
      context.addMessage(
        ai.Message.toolResult(
          toolCallId: 'call',
          name: 'pipeline_tool',
          result: 'Actual node IDs ' * 20,
        ),
      );
      context.addMessage(
        ai.Message(
          role: ai.MessageRole.user,
          content: [ai.TextContent('Continue')],
          metadata: {'ai_internal_continuation': true},
        ),
      );
      expect(
        context.getMessagesForRequest,
        throwsA(isA<AiContextLimitException>()),
      );
      expect(context.messages[1].text, contains('Original current goal'));
    },
  );

  test('current tool turn exceeding budget stops without splitting pairs', () {
    final context = UntrimmedAiContext(
      systemPrompt: 'System',
      inputTokenLimit: 100,
    );
    context.addMessage(ai.Message.user('Latest'));
    context.addMessage(
      aiAssistantMessage(
        '',
        toolCalls: [
          ai.ToolCallContent(
            id: 'call',
            name: 'pipeline_tool',
            arguments: {'action': 'list_nodes'},
          ),
        ],
      ),
    );
    context.addMessage(
      ai.Message.toolResult(
        toolCallId: 'call',
        name: 'pipeline_tool',
        result: 'result ' * 1000,
      ),
    );
    expect(
      context.getMessagesForRequest,
      throwsA(isA<AiContextLimitException>()),
    );
    expect(context.messages.last.role, ai.MessageRole.tool);
  });
  test('multilingual estimate counts CJK and tool results', () {
    expect(estimateAiTextTokens('中文上下文'), 5);
    final result = ai.Message.toolResult(
      toolCallId: 'call',
      name: 'pipeline_tool',
      result: '中文' * 100,
    );
    expect(estimateAiMessageTokens(result), greaterThan(200));
  });
  test('tool loop budget never resets after consume is denied', () {
    final budget = AiToolRoundBudget(maxRounds: 2, maxCalls: 3);
    expect(budget.consume(2), true);
    expect(budget.consume(2), false);
    expect(budget.consume(1), true);
    expect(budget.consume(1), false);
    expect(budget.rounds, 2);
    expect(budget.calls, 3);
  });
}
