import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/quick_config_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

PipelineGraph _serialGraph() => buildApplicableQuickConfigGraph(
  QuickConfig(
    id: 'preset',
    fileType: QuickFileType.audio,
    nodes: [
      PipelineNode(
        id: 'volume',
        type: PipelineStepType.audioVolume,
        params: {'volume_db': -6},
      ),
    ],
  ),
  isZh: false,
);

void main() {
  test(
    'unknown enabled legacy items cannot be applied as a partial preset',
    () {
      final config = QuickConfig(
        id: 'legacy',
        fileType: QuickFileType.audio,
        items: [
          QuickConfigItem(key: 'bitrate', params: {'bitrate': 192}),
          QuickConfigItem(key: 'future_audio_effect'),
        ],
      );
      expect(
        () => buildApplicableQuickConfigGraph(config, isZh: false),
        throwsFormatException,
      );
      config.items.last.enabled = false;
      expect(
        buildApplicableQuickConfigGraph(config, isZh: false).nodes.length,
        3,
      );
    },
  );

  test('repeated legacy items cannot silently drop their second operation', () {
    final config = QuickConfig(
      id: 'legacy',
      fileType: QuickFileType.audio,
      items: [
        QuickConfigItem(key: 'bitrate', params: {'bitrate': 192}),
        QuickConfigItem(key: 'bitrate', params: {'bitrate': 320}),
      ],
    );
    expect(
      () => buildApplicableQuickConfigGraph(config, isZh: false),
      throwsFormatException,
    );
    config.items.last.enabled = false;
    expect(
      buildApplicableQuickConfigGraph(config, isZh: false).nodes.length,
      3,
    );
  });

  test('quick conversion retains ordinary serial processing', () {
    final graph = _serialGraph();
    final quick = quickConfigFromGraph(
      graph: graph,
      fileType: QuickFileType.audio,
    );
    final rebuilt = buildApplicableQuickConfigGraph(quick, isZh: false);
    expect(
      rebuilt.nodes.map((node) => node.type),
      graph.nodes.map((node) => node.type),
    );
    expect(rebuilt.nodes[1].params, graph.nodes[1].params);
  });

  test('quick conversion cannot discard a document read-only restriction', () {
    final graph = _serialGraph()..extraFields['_fppx3_read_only'] = true;
    final original = graph.toJson();
    expect(
      () => quickConfigFromGraph(graph: graph, fileType: QuickFileType.audio),
      throwsFormatException,
    );
    expect(graph.toJson(), original);
  });

  test('quick conversion rejects named ports before recreating edges', () {
    for (final fromPort in [true, false]) {
      final graph = _serialGraph();
      if (fromPort) {
        graph.connections.first.fromPort = 'secondary';
      } else {
        graph.connections.first.toPort = 'secondary';
      }
      final original = graph.toJson();
      expect(
        () => quickConfigFromGraph(graph: graph, fileType: QuickFileType.audio),
        throwsFormatException,
      );
      expect(graph.toJson(), original);
    }
  });
}
