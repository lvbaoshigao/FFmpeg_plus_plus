import 'dart:convert';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/graph_connection_policy.dart';
import 'package:ffmpegpp_gui/services/graph_executor.dart';
import 'package:flutter_test/flutter_test.dart';

PipelineGraph _chain({List<LogicBlock>? blocks}) => PipelineGraph(
  nodes: [
    PipelineNode(id: 'source', type: PipelineStepType.start),
    PipelineNode(id: 'step', type: PipelineStepType.videoFilter),
    PipelineNode(id: 'output', type: PipelineStepType.output),
  ],
  connections: [
    PipelineConnection(
      id: 'input-edge',
      fromNodeId: 'source',
      toNodeId: 'step',
    ),
    PipelineConnection(
      id: 'output-edge',
      fromNodeId: 'step',
      toNodeId: 'output',
    ),
  ],
  logicBlocks: blocks,
);

Map<String, dynamic> _extension() => {
  'future': {
    'items': [
      1,
      true,
      null,
      {'name': '保留'},
    ],
  },
};

void main() {
  test('opaque read-only graph is preserved but cannot execute via stale plans', () {
    final graph = _chain();
    final plan = GraphExecutor.resolvePlans(graph).single;
    for (final marker in [true, null, 'unknown capability']) {
      graph.extraFields['_fppx3_read_only'] = marker;
      expect(GraphExecutor.validateDocument(graph), isEmpty);
      expect(PipelineGraph.fromJson(graph.toJson()).extraFields['_fppx3_read_only'], marker);
      expect(GraphExecutor.validateGraph(graph).join(), contains('Read-only FPPX'));
      expect(GraphExecutor.resolvePlans(graph), isEmpty);
      expect(GraphExecutor.buildBackendCalls(plan, 'in.mp4', 'out.mp4'), isNull);
      expect(plan.warnings.join(), contains('Read-only FPPX'));
    }
    graph.extraFields['_fppx3_read_only'] = false;
    expect(GraphExecutor.validateGraph(graph), isEmpty);
    expect(GraphExecutor.resolvePlans(graph), hasLength(1));
  });

  test('unknown block preserves original name and never becomes loop ten', () {
    final block = LogicBlock.fromJson({
      'id': 'future-block',
      'type': 'parallelBatchV4',
      'childNodeIds': ['step'],
      'params': {'selections': 'future shape', 'count': 10},
      'futureBlock': _extension(),
    });
    final graph = _chain(blocks: [block]);
    expect(block.type, LogicBlockType.unknown);
    expect(block.isRepeating, isFalse);
    expect(block.effectiveCount, isNot(10));
    expect(GraphExecutor.validateDocument(graph), isEmpty);
    expect(
      GraphExecutor.validateGraph(graph).join(),
      contains('parallelBatchV4'),
    );
    expect(GraphExecutor.resolvePlans(graph), isEmpty);
    for (final saved in [block, block.deepCopy(), block.copy()]) {
      expect(saved.toJson()['type'], 'parallelBatchV4');
      expect(saved.toJson()['futureBlock'], _extension());
      expect(saved.params['selections'], 'future shape');
      expect(
        LogicBlock.fromJson(saved.toJson()).unknownTypeName,
        'parallelBatchV4',
      );
    }
    final plan = ExecutionPlan(
      startNode: graph.nodes.first,
      graph: graph,
      steps: [],
    );
    expect(GraphExecutor.buildBackendCalls(plan, 'in.mp4', 'out.mp4'), isNull);
    expect(plan.warnings.join(), contains('parallelBatchV4'));
  });

  test('unknown node name and exact 128-bit IDs survive all model copies', () {
    for (final typeId in [
      'ffffffffffffffffffffffffffffffff',
      '340282366920938463463374607431768211455',
      19243,
    ]) {
      final node = PipelineNode.fromJson({
        'id': 'future-node',
        'type': 'futureTransformV5',
        'type_id': typeId,
        'params': _extension(),
        'futureNode': _extension(),
      });
      for (final copy in [node, node.copy(), node.deepCopy()]) {
        expect(copy.type, PipelineStepType.unknown);
        expect(copy.unknownTypeName, 'futureTransformV5');
        expect(copy.toJson()['type'], 'futureTransformV5');
        expect(copy.toJson()['type_id'], typeId);
        expect(copy.toJson()['futureNode'], _extension());
      }
      expect(node.unknownTypeId, typeId is int ? typeId : isNull);
    }
    expect(
      () =>
          PipelineNode.fromJson({'id': 'n', 'type': 'unknown', 'type_id': 1.0}),
      throwsFormatException,
    );
  });

  test(
    'unknown fields survive serialization, isolated undo and redo snapshots',
    () {
      final graph = _chain(
        blocks: [
          LogicBlock(
            id: 'block',
            type: LogicBlockType.group,
            childNodeIds: ['step'],
          ),
        ],
      );
      graph.extraFields.addAll({
        'documentId': 'document-stable',
        'extensions': _extension(),
        '_fppx3_read_only': true,
      });
      graph.nodes[1].extraFields.addAll(_extension());
      graph.nodes[1].params.addAll(_extension());
      graph.connections.first.extraFields.addAll(_extension());
      graph.logicBlocks.single.extraFields.addAll(_extension());
      graph.logicBlocks.single.params.addAll(_extension());
      final before = graph.toJson();
      final encoded = jsonDecode(jsonEncode(before)) as Map<String, dynamic>;
      final reopened = PipelineGraph.fromJson(encoded);
      expect(reopened.toJson(), before);
      final undo = reopened.deepCopy();
      final redo = undo.deepCopy();
      expect(undo.toJson(), before);
      expect(redo.toJson(), before);
      (reopened.extraFields['extensions']['future']['items'] as List).clear();
      (reopened.nodes[1].extraFields['future']['items'] as List).clear();
      (reopened.nodes[1].params['future']['items'] as List).clear();
      (reopened.connections.first.extraFields['future']['items'] as List)
          .clear();
      (reopened.logicBlocks.single.extraFields['future']['items'] as List)
          .clear();
      (reopened.logicBlocks.single.params['future']['items'] as List).clear();
      expect(undo.toJson(), before);
      expect(redo.toJson(), before);
      final emitted = undo.toJson();
      (emitted['nodes'][1]['future']['items'] as List).clear();
      expect(
        undo.toJson(),
        before,
        reason: 'toJson must not expose mutable extension aliases',
      );
    },
  );

  test('copy remaps known references and preserves edge IDs in snapshots', () {
    final block = LogicBlock(
      id: 'block',
      type: LogicBlockType.selectiveLoop,
      childNodeIds: ['step'],
      params: {
        'selections': [
          {'nodeId': 'step', 'annotation': 'step'},
        ],
      },
      extraFields: _extension(),
    );
    final graph = _chain(blocks: [block]);
    graph.extraFields.addAll({
      'documentId': 'original',
      'extensions': _extension(),
    });
    final edge = graph.connections.first;
    edge.fromPort = 'media-out';
    edge.toPort = 'main-video';
    edge.order = 3;
    edge.extraFields.addAll(_extension());
    final copy = graph.copy();
    expect(
      copy.nodes
          .map((node) => node.id)
          .toSet()
          .intersection(graph.nodes.map((node) => node.id).toSet()),
      isEmpty,
    );
    expect(copy.connections.first.id, isNot(edge.id));
    expect(copy.connections.first.fromNodeId, copy.nodes.first.id);
    expect(copy.connections.first.toNodeId, copy.nodes[1].id);
    expect(copy.connections.first.fromPort, 'media-out');
    expect(copy.connections.first.toPort, 'main-video');
    expect(copy.connections.first.order, 3);
    expect(copy.connections.first.extraFields, edge.extraFields);
    expect(copy.logicBlocks.single.id, isNot(block.id));
    expect(copy.logicBlocks.single.childNodeIds, [copy.nodes[1].id]);
    expect(
      copy.logicBlocks.single.params['selections'][0]['nodeId'],
      copy.nodes[1].id,
    );
    expect(
      copy.logicBlocks.single.params['selections'][0]['annotation'],
      'step',
    );
    expect(copy.logicBlocks.single.extraFields, block.extraFields);
    expect(copy.extraFields['documentId'], isNot('original'));
    expect(copy.extraFields['extensions'], graph.extraFields['extensions']);
    expect(graph.deepCopy().connections.first.toJson(), edge.toJson());
    expect(GraphExecutor.validateDocument(copy), isEmpty);
    (copy.connections.first.extraFields['future']['items'] as List).clear();
    (copy.logicBlocks.single.params['selections'] as List).clear();
    expect(edge.extraFields, _extension());
    expect(block.params['selections'], hasLength(1));
  });

  test(
    'copyWith retains root extensions and stable identity for editor lists',
    () {
      final graph = _chain();
      graph.extraFields.addAll({
        'documentId': 'stable',
        'futureGraph': _extension(),
        '_fppx3_read_only': true,
      });
      final copy = graph.copyWith(
        nodes: graph.nodes.map((node) => node.deepCopy()).toList(),
        connections: [],
        logicBlocks: [],
      );
      expect(copy.extraFields, graph.extraFields);
      expect(copy.extraFields['documentId'], 'stable');
      expect(copy.nodes.first.id, graph.nodes.first.id);
      expect(copy.toJson()['_fppx3_read_only'], isTrue);
      (copy.extraFields['futureGraph']['future']['items'] as List).clear();
      expect(graph.extraFields['futureGraph'], _extension());
    },
  );

  for (final invalid in [null, [], 'not-object', 7, false]) {
    test(
      'node and block params reject non-object $invalid with FormatException',
      () {
        expect(
          () => PipelineNode.fromJson({
            'id': 'n',
            'type': 'start',
            'params': invalid,
          }),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains('params'),
            ),
          ),
        );
        expect(
          () => LogicBlock.fromJson({
            'id': 'b',
            'type': 'loop',
            'params': invalid,
          }),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains('params'),
            ),
          ),
        );
      },
    );
  }

  test(
    'malformed known fields provide format diagnostics instead of TypeError',
    () {
      for (final field in ['nodes', 'connections', 'logicBlocks']) {
        expect(
          () => PipelineGraph.fromJson({field: {}}),
          throwsFormatException,
        );
        expect(
          () => PipelineGraph.fromJson({
            field: [1],
          }),
          throwsFormatException,
        );
      }
      for (final field in ['gate', 'gateType']) {
        expect(
          () => PipelineNode.fromJson({'id': 'n', 'type': 'start', field: 1}),
          throwsFormatException,
        );
      }
      expect(
        () => PipelineNode.fromJson({
          'id': 'n',
          'type': 'start',
          'gate': 'const1',
          'gateType': 2,
        }),
        throwsFormatException,
      );
      expect(
        () => PipelineNode.fromJson({
          'id': 'n',
          'type': 'start',
          'x': double.nan,
        }),
        throwsFormatException,
      );
      expect(
        () => LogicBlock.fromJson({
          'id': 'b',
          'type': 'loop',
          'childNodeIds': [1],
        }),
        throwsFormatException,
      );
      for (final order in [-1, 0.5, '1', null]) {
        expect(
          () => PipelineConnection.fromJson({
            'id': 'e',
            'from': 'n',
            'to': 'n',
            'order': order,
          }),
          throwsFormatException,
        );
      }
      expect(
        () => PipelineConnection.fromJson({
          'id': 'e',
          'from': 'n',
          'to': 'n',
          'fromPort': null,
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'empty and incomplete documents save but cannot produce execution plans',
    () {
      for (final graph in [
        PipelineGraph(),
        PipelineGraph(
          nodes: [PipelineNode(id: 'source', type: PipelineStepType.start)],
        ),
        _chain()..connections.clear(),
      ]) {
        expect(GraphExecutor.validateDocument(graph), isEmpty);
        expect(PipelineGraph.fromJson(graph.toJson()).toJson(), graph.toJson());
        expect(GraphExecutor.validateGraph(graph), isNotEmpty);
        expect(GraphExecutor.resolvePlans(graph), isEmpty);
        final plan = ExecutionPlan(
          startNode: PipelineNode(id: 's', type: PipelineStepType.start),
          steps: [],
          graph: graph,
        );
        expect(
          GraphExecutor.buildBackendCalls(plan, 'in.mp4', 'out.mp4'),
          isNull,
        );
      }
    },
  );

  test('missing plugin and unknown semantics remain editable documents', () {
    final graph = _chain();
    graph.nodes[1].type = PipelineStepType.plugin;
    expect(GraphExecutor.validateDocument(graph), isEmpty);
    expect(GraphExecutor.validateGraph(graph), isNotEmpty);
    expect(GraphExecutor.resolvePlans(graph), isEmpty);
    graph.nodes[1].type = PipelineStepType.unknown;
    graph.nodes[1].unknownTypeName = 'futureTransform';
    graph.connections.first.kind = 'future-channel';
    expect(GraphExecutor.validateDocument(graph), isEmpty);
    expect(
      GraphExecutor.validateGraph(graph).join(),
      contains('futureTransform'),
    );
  });

  test(
    'structural validation catches duplicate identities and missing references',
    () {
      final graph = _chain(
        blocks: [
          LogicBlock(
            id: 'b',
            type: LogicBlockType.group,
            childNodeIds: ['missing'],
          ),
        ],
      );
      graph.nodes.add(graph.nodes[1].deepCopy());
      graph.connections.add(graph.connections.first.deepCopy());
      graph.logicBlocks.add(graph.logicBlocks.first.deepCopy());
      graph.connections.add(
        PipelineConnection(
          id: 'broken',
          fromNodeId: 'missing',
          toNodeId: 'output',
        ),
      );
      final errors = GraphExecutor.validateDocument(graph).join(';');
      expect(errors, contains('duplicates ID'));
      expect(errors, contains('missing source'));
      expect(errors, contains('missing node'));
      expect(GraphExecutor.resolvePlans(graph), isEmpty);
    },
  );

  test(
    'structural validation rejects nested non-finite and unsupported values',
    () {
      final graph = _chain();
      graph.nodes[1].params['nested'] = [double.infinity];
      graph.connections.first.extraFields['bad'] = double.nan;
      graph.logicBlocks.add(
        LogicBlock(id: 'b', type: LogicBlockType.group, width: double.infinity),
      );
      graph.extraFields['date'] = DateTime(2026);
      final errors = GraphExecutor.validateDocument(graph).join(';');
      expect(errors, contains('params.nested[0] must be finite'));
      expect(errors, contains('geometry must be finite'));
      expect(errors, contains('JSON scalar'));
    },
  );

  for (final entry in {
    'condField': 'futureField',
    'condOp': 'futureOp',
    'condElse': 'futureElse',
  }.entries) {
    test(
      'future condition enum ${entry.key} saves unchanged but cannot run',
      () {
        final graph = _chain(
          blocks: [
            LogicBlock(
              id: 'b',
              type: LogicBlockType.condition,
              childNodeIds: ['step'],
              params: {entry.key: entry.value},
            ),
          ],
        );
        expect(GraphExecutor.validateDocument(graph), isEmpty);
        expect(GraphExecutor.validateGraph(graph).join(), contains(entry.key));
        expect(GraphExecutor.resolvePlans(graph), isEmpty);
        expect(
          PipelineGraph.fromJson(graph.toJson())
              .logicBlocks
              .single
              .params[entry.key],
          entry.value,
        );
      },
    );
  }

  for (final entry in {
    'countMode': 'futureCount',
    'mode': 'futureMode',
    'onError': 'futurePolicy',
  }.entries) {
    test('future loop enum $entry saves unchanged but cannot run', () {
      final graph = _chain(
        blocks: [
          LogicBlock(
            id: 'b',
            type: LogicBlockType.loop,
            childNodeIds: ['step'],
            params: {entry.key: entry.value},
          ),
        ],
      );
      expect(GraphExecutor.validateDocument(graph), isEmpty);
      expect(GraphExecutor.validateGraph(graph).join(), contains(entry.key));
      expect(GraphExecutor.resolvePlans(graph), isEmpty);
    });
  }

  test(
    'future gate and named ports are retained but unsupported at runtime',
    () {
      final graph = _chain();
      graph.nodes.add(
        PipelineNode(
          id: 'gate',
          type: PipelineStepType.start,
          gateType: 'futureGate',
        ),
      );
      expect(GraphExecutor.validateDocument(graph), isEmpty);
      expect(GraphExecutor.validateGraph(graph).join(), contains('futureGate'));
      graph.nodes.removeLast();
      graph.connections.first.fromPort = '';
      graph.connections.first.toPort = 'main';
      graph.connections.first.order = 0;
      final saved = PipelineGraph.fromJson(graph.toJson());
      expect(saved.connections.first.fromPort, '');
      expect(saved.connections.first.toPort, 'main');
      expect(saved.connections.first.order, 0);
      expect(GraphExecutor.validateDocument(saved), isEmpty);
      expect(
        GraphExecutor.validateGraph(saved).join(),
        contains('Named connection ports'),
      );
      expect(GraphExecutor.resolvePlans(saved), isEmpty);
    },
  );

  test('stale plans recheck unknown semantics before constructing calls', () {
    final block = LogicBlock(
      id: 'b',
      type: LogicBlockType.loop,
      childNodeIds: ['step'],
    );
    final graph = _chain(blocks: [block]);
    final plan = GraphExecutor.resolvePlans(graph).single;
    block.type = LogicBlockType.unknown;
    block.unknownTypeName = 'futureLoop';
    expect(GraphExecutor.buildBackendCalls(plan, 'in.mp4', 'out.mp4'), isNull);
    expect(plan.warnings.join(), contains('futureLoop'));
  });

  test('edge ordering never enables unimplemented multiple data inputs', () {
    final graph = _chain();
    graph.nodes.add(PipelineNode(id: 'source2', type: PipelineStepType.start));
    graph.connections.add(
      PipelineConnection(
        id: 'second-input',
        fromNodeId: 'source2',
        toNodeId: 'step',
        order: 1,
      ),
    );
    expect(GraphExecutor.validateDocument(graph), isEmpty);
    expect(GraphExecutor.validateGraph(graph).join(), contains('单输入'));
    expect(GraphExecutor.resolvePlans(graph), isEmpty);
    expect(
      GraphConnectionPolicy.connectionError(
        graph.nodes,
        graph.connections.take(2).toList(),
        'source2',
        'step',
      ),
      contains('one data input'),
    );
  });
}
