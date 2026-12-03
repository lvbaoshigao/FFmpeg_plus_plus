import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/plugins/plugin_node_catalog.dart';
import 'package:ffmpegpp_gui/services/ai_graph_edit.dart';
import 'package:ffmpegpp_gui/services/graph_connection_policy.dart';
import 'package:ffmpegpp_gui/services/graph_executor.dart';
import 'package:ffmpegpp_gui/services/quick_config_pipeline.dart';
import 'package:ffmpegpp_gui/widgets/node_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'plugin_node_test.dart' as fixture;

PluginManifest manifestWith(Map<String, dynamic> extra, {String? id}) {
  final data = fixture.fixture().toJson();
  if (id != null) data['id'] = id;
  final node = Map<String, dynamic>.from(
    (data['Node_info'] as List).single as Map,
  );
  node.addAll(extra);
  data['Node_info'] = [node];
  return PluginManifest.fromJson(data);
}

void main() {
  setUp(() => PluginNodeCatalog.instance.clear());
  tearDown(() => PluginNodeCatalog.instance.clear());

  test('built-in selector identities stay synchronized with model enum', () {
    expect(
      pluginBuiltinNodeTypes,
      PipelineStepType.values
          .where(
            (type) =>
                type != PipelineStepType.plugin &&
                type != PipelineStepType.unknown,
          )
          .map((type) => type.name)
          .toSet(),
    );
  });

  test(
    'upstream deny is shared by candidate AI and whole graph validation',
    () {
      final manifest = manifestWith({
        'connection_rules': {
          'upstream': {
            'deny': [
              {'builtin_type': 'start'},
            ],
          },
        },
      });
      PluginNodeCatalog.instance.replaceAll([manifest]);
      final graph = fixture.graphFor(fixture.pluginNode(manifest));
      final expected = GraphConnectionPolicy.connectionError(
        graph.nodes,
        [],
        's',
        'p',
      );
      expect(expected, contains('denied'));
      expect(
        AiGraphEditBatch.connectionError(graph.nodes, [], 's', 'p'),
        expected,
      );
      expect(GraphExecutor.validateGraph(graph).join(), contains(expected!));
    },
  );

  test(
    'either endpoint deny wins and plugin selectors use qualified identity',
    () {
      final first = manifestWith({
        'connection_rules': {
          'downstream': {
            'deny': [
              {'plugin_id': 'org.demo.second', 'node_id': 'volume'},
            ],
          },
        },
      });
      final second = manifestWith({}, id: 'org.demo.second');
      PluginNodeCatalog.instance.replaceAll([first, second]);
      final a = fixture.pluginNode(first);
      final b = fixture.pluginNode(second).deepCopy();
      final secondNode = PipelineNode(
        id: 'second',
        type: b.type,
        params: b.params,
      );
      expect(
        GraphConnectionPolicy.connectionError(
          [a, secondNode],
          [],
          a.id,
          secondNode.id,
        ),
        contains('denied'),
      );
      expect(
        GraphConnectionPolicy.connectionError(
          [a, secondNode],
          [],
          secondNode.id,
          a.id,
        ),
        isNull,
      );
      final different = manifestWith({}, id: 'org.demo.different');
      PluginNodeCatalog.instance.replaceAll([first, different]);
      final c = fixture.pluginNode(different);
      expect(GraphConnectionPolicy.restrictionError(a, c), isNull);
    },
  );

  test('category deny also applies to control edges', () {
    final manifest = manifestWith({
      'connection_rules': {
        'upstream': {
          'deny': [
            {'category': 'control'},
          ],
        },
      },
    });
    PluginNodeCatalog.instance.replaceAll([manifest]);
    final node = fixture.pluginNode(manifest);
    final gate = PipelineNode(
      id: 'g',
      type: PipelineStepType.start,
      gateType: 'const1',
    );
    expect(GraphConnectionPolicy.categoryOf(gate), 'control');
    expect(
      GraphConnectionPolicy.connectionError(
        [gate, node],
        [],
        'g',
        'p',
        kind: 'control',
      ),
      contains('denied'),
    );
    expect(
      GraphExecutor.validateGraph(fixture.graphFor(node, control: true)).join(),
      contains('denied'),
    );
  });

  test('default allow never relaxes media ports single input or cycles', () {
    final manifest = fixture.fixture(logic: false);
    PluginNodeCatalog.instance.replaceAll([manifest]);
    final node = fixture.pluginNode(manifest);
    final video = PipelineNode(
      id: 's',
      type: PipelineStepType.start,
      params: {'file_media_type': 'video'},
    );
    expect(
      GraphConnectionPolicy.connectionError([video, node], [], 's', 'p'),
      contains('Incompatible media'),
    );
    final audio = PipelineNode(
      id: 's',
      type: PipelineStepType.start,
      params: {'file_media_type': 'audio'},
    );
    final next = PipelineNode(id: 'next', type: PipelineStepType.audioVolume);
    expect(
      GraphConnectionPolicy.connectionError(
        [audio, node],
        [],
        's',
        'p',
        kind: 'control',
      ),
      contains('control ports'),
    );
    final occupied = [
      PipelineConnection(id: 'in', fromNodeId: 'next', toNodeId: 'p'),
    ];
    expect(
      GraphConnectionPolicy.connectionError(
        [audio, node, next],
        occupied,
        's',
        'p',
      ),
      contains('one data input'),
    );
    final reverse = [
      PipelineConnection(id: 'out', fromNodeId: 'next', toNodeId: 'p'),
    ];
    expect(
      GraphConnectionPolicy.connectionError([node, next], reverse, 'p', 'next'),
      contains('cycle'),
    );
  });

  test(
    'forged snapshot cannot erase live deny and an old plan rechecks rules',
    () {
      final plain = fixture.fixture();
      PluginNodeCatalog.instance.replaceAll([plain]);
      final graph = fixture.graphFor(fixture.pluginNode(plain));
      final plan = GraphExecutor.resolvePlans(graph).single;
      final denied = manifestWith({
        'connection_rules': {
          'downstream': {
            'deny': [
              {'category': 'output'},
            ],
          },
        },
      });
      PluginNodeCatalog.instance.replaceAll([denied]);
      expect(GraphExecutor.validateGraph(graph).join(), contains('denied'));
      expect(
        GraphExecutor.buildBackendCalls(
          plan,
          '/tmp/input.wav',
          '/tmp/output.wav',
        ),
        isNull,
      );
      PluginNodeCatalog.instance.clear();
      expect(GraphExecutor.validateGraph(graph), isNotEmpty);
    },
  );

  test(
    'default color survives missing snapshot and user override has priority',
    () {
      final manifest = manifestWith({'default_color': '#12aB34'});
      PluginNodeCatalog.instance.replaceAll([manifest]);
      final node = fixture.pluginNode(manifest);
      expect(node.displayNodeColor, 0xFF12AB34);
      final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
      expect(
        nodeAccentColor(
          node.type,
          scheme,
          defaultColor: manifest.nodes.single.defaultColor,
        ),
        const Color(0xFF12AB34).withAlpha(180),
      );
      node.params['node_color'] = 0xFF123456;
      expect(node.displayNodeColor, 0xFF123456);
      node.params.remove('node_color');
      PluginNodeCatalog.instance.clear();
      expect(node.displayNodeColor, 0xFF12AB34);
      expect(node.pluginUnavailableReason, isNotNull);
      expect(
        PipelineNode(
          id: 'old',
          type: PipelineStepType.audioVolume,
        ).displayNodeColor,
        isNull,
      );
    },
  );

  test(
    'compiled calls carry branch identities dependencies and terminal markers',
    () {
      final manifest = fixture.fixture();
      PluginNodeCatalog.instance.replaceAll([manifest]);
      final graph = fixture.graphFor(fixture.pluginNode(manifest));
      graph.nodes.add(
        PipelineNode(id: 'volume2', type: PipelineStepType.audioVolume),
      );
      graph.connections
        ..removeWhere((edge) => edge.id == 'b')
        ..add(
          PipelineConnection(id: 'b1', fromNodeId: 'p', toNodeId: 'volume2'),
        )
        ..add(
          PipelineConnection(id: 'b2', fromNodeId: 'volume2', toNodeId: 'o'),
        );
      final calls = GraphExecutor.buildBackendCalls(
        GraphExecutor.resolvePlans(graph).single,
        '/tmp/in.wav',
        '/tmp/out.wav',
      )!;
      final processing = calls
          .where((call) => call.action != '_cleanup')
          .toList();
      expect(processing, hasLength(2));
      expect(processing.first.producerId, isNotNull);
      expect(processing.first.dependencyIds, isEmpty);
      expect(processing.last.dependencyIds, [processing.first.producerId]);
      expect(processing.first.terminalOutput, isFalse);
      expect(processing.last.terminalOutput, isTrue);
      final back = BackendCall.fromJson(processing.last.toJson());
      expect(back.producerId, processing.last.producerId);
      expect(back.dependencyIds, processing.last.dependencyIds);
      expect(back.terminalOutput, isTrue);
      expect(
        calls
            .where((call) => call.action == '_cleanup')
            .every((call) => call.producerId == null),
        isTrue,
      );
    },
  );

  test(
    'task outcomes restore legacy output and reset none without stale metadata',
    () {
      final task = TaskInfo(
        id: 't',
        videoId: 'v',
        filename: 'x',
        inputPath: 'in',
        outputPath: 'out',
        config: TranscodeConfig(),
        status: TaskStatus.completed,
        outputOutcome: TaskOutputOutcome.none,
        outputReason: 'filtered',
        outputSize: 10,
      );
      final back = TaskInfo.fromJson(task.toJson());
      expect(back.outputOutcome, TaskOutputOutcome.none);
      expect(back.outputReason, 'filtered');
      final retried = back.copyWith(clearOutputResult: true);
      expect(retried.outputOutcome, TaskOutputOutcome.pending);
      expect(retried.outputReason, isNull);
      expect(retried.outputSize, isNull);
      final legacy = task.toJson()
        ..remove('output_outcome')
        ..remove('output_reason');
      expect(
        TaskInfo.fromJson(legacy).outputOutcome,
        TaskOutputOutcome.produced,
      );
    },
  );

  test('quick plugin catalog and serial validation respect live deny', () {
    final allowed = fixture.fixture();
    PluginNodeCatalog.instance.replaceAll([allowed]);
    expect(availableQuickPluginNodes(QuickFileType.audio), hasLength(1));
    expect(availableQuickPluginNodes(QuickFileType.video), isEmpty);
    final denied = manifestWith({
      'connection_rules': {
        'upstream': {
          'deny': [
            {'category': 'source'},
          ],
        },
      },
    });
    PluginNodeCatalog.instance.replaceAll([denied]);
    expect(availableQuickPluginNodes(QuickFileType.audio), isEmpty);
    final config = QuickConfig(
      id: 'q',
      fileType: QuickFileType.audio,
      nodes: [fixture.pluginNode(denied)],
    );
    expect(validateQuickConfigNodes(config).join(), contains('denied'));
    expect(
      () => buildGraphFromQuickConfig(config, isZh: false),
      throwsFormatException,
    );
  });
}
