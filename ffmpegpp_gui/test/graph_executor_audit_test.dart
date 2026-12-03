import 'dart:collection';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/graph_executor.dart';
import 'package:flutter_test/flutter_test.dart';

class _CountingList<T> extends ListBase<T> {
  _CountingList(this.values);

  final List<T> values;
  int reads = 0;

  @override
  int get length => values.length;

  @override
  set length(int value) => values.length = value;

  @override
  T operator [](int index) {
    reads++;
    return values[index];
  }

  @override
  void operator []=(int index, T value) => values[index] = value;
}

PipelineGraph _chain(int processingNodes) {
  final nodes = <PipelineNode>[
    PipelineNode(id: 'start', type: PipelineStepType.start),
    for (var i = 0; i < processingNodes; i++)
      PipelineNode(id: 'step$i', type: PipelineStepType.videoFilter),
    PipelineNode(id: 'output', type: PipelineStepType.output),
  ];
  return PipelineGraph(
    nodes: nodes,
    connections: [
      for (var i = 1; i < nodes.length; i++)
        PipelineConnection(
          id: 'edge$i',
          fromNodeId: nodes[i - 1].id,
          toNodeId: nodes[i].id,
        ),
    ],
  );
}

void main() {
  test('plan traversal scans source lists linearly', () {
    final source = _chain(300);
    final nodes = _CountingList(source.nodes);
    final connections = _CountingList(source.connections);
    final graph = PipelineGraph(nodes: nodes, connections: connections);

    final plans = GraphExecutor.resolvePlans(graph);

    expect(plans, hasLength(1));
    expect(plans.single.steps, hasLength(300));
    expect(
      nodes.reads + connections.reads,
      lessThan(30 * (nodes.length + connections.length)),
      reason: 'Each visited edge must not rescan the complete graph.',
    );
  });

  test(
    'call construction scans source lists linearly without control gates',
    () {
      final source = _chain(300);
      final nodes = _CountingList(source.nodes);
      final connections = _CountingList(source.connections);
      final graph = PipelineGraph(nodes: nodes, connections: connections);
      final plan = GraphExecutor.resolvePlans(graph).single;
      nodes.reads = 0;
      connections.reads = 0;

      final calls = GraphExecutor.buildBackendCalls(
        plan,
        '/tmp/input.mp4',
        '/tmp/output.mp4',
      );

      expect(calls, isNotNull);
      expect(calls!.where((call) => call.action != '_cleanup'), hasLength(300));
      expect(
        nodes.reads + connections.reads,
        lessThan(10 * (nodes.length + connections.length)),
      );
    },
  );

  test('deep data paths validate and resolve without recursive traversal', () {
    final graph = _chain(12000);

    expect(GraphExecutor.validateGraph(graph), isEmpty);
    final plan = GraphExecutor.resolvePlans(graph).single;
    expect(plan.steps, hasLength(12000));
    expect(plan.steps.first.nodes.single.id, 'step0');
    expect(plan.steps.last.nodes.single.id, 'step11999');
  });

  test('deep cycles are reported as validation errors', () {
    final graph = _chain(12000);
    graph.connections.add(
      PipelineConnection(
        id: 'cycle',
        fromNodeId: 'step11999',
        toNodeId: 'step0',
      ),
    );

    expect(GraphExecutor.validateGraph(graph), contains('存在循环连线'));
  });

  test('resolution preserves source and output order after graph edits', () {
    final graph = _chain(1);
    graph.nodes.add(PipelineNode(id: 'output2', type: PipelineStepType.output));
    graph.connections.add(
      PipelineConnection(
        id: 'branch',
        fromNodeId: 'step0',
        toNodeId: 'output2',
      ),
    );

    expect(GraphExecutor.resolvePlans(graph).map((p) => p.outputNode!.id), [
      'output',
      'output2',
    ]);
    graph.connections.removeWhere((edge) => edge.id == 'branch');
    expect(GraphExecutor.validateDocument(graph), isEmpty);
    expect(GraphExecutor.validateGraph(graph), isNotEmpty);
    expect(GraphExecutor.resolvePlans(graph), isEmpty);
    graph.nodes.removeWhere((node) => node.id == 'output2');
    expect(GraphExecutor.resolvePlans(graph).map((p) => p.outputNode!.id), [
      'output',
    ]);
  });
}
