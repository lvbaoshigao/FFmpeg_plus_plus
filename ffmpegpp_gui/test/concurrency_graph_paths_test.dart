import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/graph_executor.dart';
import 'package:flutter_test/flutter_test.dart';

PipelineGraph _graph() => PipelineGraph(
  nodes: [
    PipelineNode(id: 'source', type: PipelineStepType.start),
    PipelineNode(
      id: 'clip',
      type: PipelineStepType.clip,
      params: {'start_time': 0.0, 'end_time': 1.0},
    ),
    PipelineNode(id: 'filter', type: PipelineStepType.videoFilter),
    PipelineNode(id: 'output', type: PipelineStepType.output),
  ],
  connections: [
    PipelineConnection(id: 'a', fromNodeId: 'source', toNodeId: 'clip'),
    PipelineConnection(id: 'b', fromNodeId: 'clip', toNodeId: 'filter'),
    PipelineConnection(id: 'c', fromNodeId: 'filter', toNodeId: 'output'),
  ],
);

void main() {
  for (final basename in ['a' * 240, '影' * 80]) {
    test(
      'intermediate names remain creatable for valid long source names',
      () async {
        final graph = _graph();
        final calls = GraphExecutor.buildBackendCalls(
          GraphExecutor.resolvePlans(graph).single,
          '/input/$basename.mp4',
          '/output/result.mp4',
        )!;
        final intermediate = File(calls.first.params['output'] as String);
        expect(
          utf8.encode(intermediate.uri.pathSegments.last).length,
          lessThanOrEqualTo(255),
        );
        await intermediate.create();
        addTearDown(() => intermediate.delete());
        expect(await intermediate.exists(), isTrue);
        expect(calls[1].params['input'], intermediate.path);
      },
    );
  }

  test(
    'extensionless inputs cannot create nested intermediate suffixes',
    () async {
      final graph = _graph();
      final calls = GraphExecutor.buildBackendCalls(
        GraphExecutor.resolvePlans(graph).single,
        '/input/dotted.parent/movie',
        '/output/result.mp4',
      )!;
      final intermediate = File(calls.first.params['output'] as String);
      expect(intermediate.path, endsWith('.mkv'));
      expect(await intermediate.parent.exists(), isTrue);
      await intermediate.create();
      addTearDown(() => intermediate.delete());
      expect(calls[1].params['input'], intermediate.path);
    },
  );
}
