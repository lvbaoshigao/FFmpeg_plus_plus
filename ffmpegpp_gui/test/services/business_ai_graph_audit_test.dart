import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/ai_graph_edit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final cases = [
    ('speed', <String, dynamic>{'custom_speed': 'true'}),
    (
      'speed',
      <String, dynamic>{'custom_speed': true, 'custom_speed_value': 'fast'},
    ),
    ('speed', <String, dynamic>{'custom_speed': true, 'custom_speed_value': 0}),
    ('avProcess', <String, dynamic>{'rate_mode': 'crf', 'crf': 23.5}),
  ];
  for (final (type, params) in cases) {
    test('invalid $type parameters reject the whole AI draft: $params', () {
      final nodes = [
        PipelineNode(id: 'source', type: PipelineStepType.start),
        PipelineNode(id: 'output', type: PipelineStepType.output),
      ];
      final connections = [
        PipelineConnection(
          id: 'edge',
          fromNodeId: 'source',
          toNodeId: 'output',
        ),
      ];
      final before = PipelineGraph(
        nodes: nodes,
        connections: connections,
      ).toJson();
      expect(
        () => AiGraphEditBatch.prepare(
          nodes: nodes,
          connections: connections,
          operations: [
            {
              'action': 'rename_node',
              'arguments': ['source', 'Changed'],
            },
            {
              'action': 'add_node',
              'arguments': [type, 1, 2, params],
            },
          ],
        ),
        throwsFormatException,
      );
      expect(
        PipelineGraph(nodes: nodes, connections: connections).toJson(),
        before,
      );
    });
  }

  test('valid custom speed and integer CRF retain their types', () {
    AiGraphEditBatch.validateParams(
      PipelineNode(
        id: 'speed',
        type: PipelineStepType.speed,
        params: {'custom_speed': true, 'custom_speed_value': 2.5},
      ),
    );
    AiGraphEditBatch.validateParams(
      PipelineNode(
        id: 'transcode',
        type: PipelineStepType.avProcess,
        params: {'rate_mode': 'crf', 'crf': 23},
      ),
    );
  });
}
