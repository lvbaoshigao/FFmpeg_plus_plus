import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/backend_client.dart';
import 'package:ffmpegpp_gui/services/fppx2_service.dart';
import 'package:ffmpegpp_gui/services/graph_executor.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:flutter_test/flutter_test.dart';

class _FormatBackend extends BackendClient {
  _FormatBackend() : super(NativeProcessManager());

  Map<String, dynamic> importReply = {
    'success': true,
    'data': <String, dynamic>{},
  };
  Map<String, dynamic> exportReply = {
    'success': true,
    'data': <String, dynamic>{'format_version': 3},
  };
  Map<String, dynamic> legacyReply = {'success': true};
  int? lastFormatVersion;
  int? lastMode;
  Map<String, dynamic>? lastGraph;
  List<dynamic>? lastQuickItems;
  int exportCalls = 0;

  @override
  Future<Map<String, dynamic>> fppxImport(
    String path, {
    bool force = false,
    String password = '',
  }) async {
    return importReply;
  }

  @override
  Future<Map<String, dynamic>> fppx2Export(
    String path, {
    required int mode,
    required String description,
    Map<String, dynamic>? graph,
    List<dynamic>? quickItems,
    bool encrypted = false,
    String password = '',
    int encryptAlgo = 0x02,
    int? formatVersion,
  }) async {
    exportCalls++;
    lastFormatVersion = formatVersion;
    lastMode = mode;
    lastGraph = graph;
    lastQuickItems = quickItems;
    return exportReply;
  }

  @override
  Future<Map<String, dynamic>> fppxLegacyExport(
    String path, {
    required Map<String, dynamic> graph,
    required String description,
  }) async => legacyReply;
}

PipelineGraph _graph({bool readOnly = false}) => PipelineGraph(
  nodes: [
    PipelineNode(
      id: 'start-id',
      type: PipelineStepType.start,
      params: {'file_media_type': 'video'},
      x: 0,
      y: 0,
      extraFields: {
        'node_vendor': {
          'rank': 9,
          'flags': [true, null, 'future'],
        },
      },
    ),
    PipelineNode(
      id: 'output-id',
      type: PipelineStepType.output,
      params: {},
      x: 140,
      y: 20,
    ),
    PipelineNode(
      id: 'unknown-node-id',
      type: PipelineStepType.unknown,
      unknownTypeName: 'futureNodeKind',
      rawTypeId: '340282366920938463463374607431768211455',
      params: {
        'future_parameter': {'kept': true},
      },
      extraFields: {'future_node_metadata': 'preserved'},
    ),
  ],
  connections: [
    PipelineConnection(
      id: 'stable-edge-identity',
      fromNodeId: 'start-id',
      toNodeId: 'output-id',
      kind: 'data',
      fromPort: 'out',
      toPort: 'in',
      order: 3,
      extraFields: {
        'edge_vendor': {'confidence': 0.75},
      },
    ),
  ],
  logicBlocks: [
    LogicBlock(
      id: 'unknown-block-id',
      type: LogicBlockType.unknown,
      unknownTypeName: 'futureRetryPolicy',
      name: 'Opaque retry rule',
      childNodeIds: const [],
      params: {
        'retryBudget': 6,
        'futurePolicy': {'enabled': false},
      },
      extraFields: {'block_vendor': 'opaque-extension'},
    ),
  ],
  extraFields: {
    'documentId': 'workflow-document-42',
    'producer_extra': {
      'revision': 17,
      'nested': [1, 'two', false],
    },
    if (readOnly) '_fppx3_read_only': true,
  },
);

void main() {
  late _FormatBackend backend;
  late FppxService service;

  setUp(() {
    backend = _FormatBackend();
    service = FppxService(backend);
  });

  tearDown(() => backend.dispose());

  test(
    'GUI selects V3 by default and verifies the native response version',
    () async {
      final graph = _graph();
      final result = await service.exportGraph(
        graph,
        '/tmp/default-v3.fppx',
        description: 'V3 workflow',
        newFormat: true,
      );
      expect(result.success, isTrue);
      expect(backend.lastFormatVersion, 3);
      expect(backend.lastGraph, graph.toJson());

      backend.exportReply = {
        'success': true,
        'data': {'format_version': 2},
      };
      final falseSuccess = await service.exportGraph(
        graph,
        '/tmp/backend-fell-back-to-v2.fppx',
        description: 'must not be mislabeled',
        newFormat: true,
      );
      expect(falseSuccess.success, isFalse);
      expect(falseSuccess.error, contains('V3'));

      backend.exportReply = {'success': true};
      final explicitV2 = await service.exportGraph(
        graph,
        '/tmp/explicit-v2.fppx',
        description: 'legacy caller compatibility',
        newFormat: true,
        formatVersion: 2,
      );
      expect(explicitV2.success, isTrue);
      expect(backend.lastFormatVersion, 2);

      backend.exportReply = {
        'success': true,
        'data': {'format_version': 3},
      };
      final legacy = await service.exportGraph(
        graph,
        '/tmp/legacy.fppx',
        description: 'legacy format',
        newFormat: false,
      );
      expect(legacy.success, isTrue);
    },
  );

  test(
    'quick V3 export is explicit and requires a confirmed V3 response',
    () async {
      final result = await service.exportQuickItems(
        '/tmp/quick-v3.fppx',
        description: 'Quick typed payload',
        items: [
          {
            'key': 'bitrate',
            'params': {'crf': 22},
            'enabled': true,
          },
        ],
      );
      expect(result.success, isTrue);
      expect(backend.lastMode, FppxService.modeQuick);
      expect(backend.lastFormatVersion, 3);
      expect(backend.lastQuickItems, [
        {
          'key': 'bitrate',
          'params': {'crf': 22},
          'enabled': true,
        },
      ]);

      backend.exportReply = {
        'success': true,
        'data': {'format_version': 2},
      };
      final downgraded = await service.exportQuickItems(
        '/tmp/quick-downgraded.fppx',
        description: 'must reject fallback',
        items: const [],
      );
      expect(downgraded.success, isFalse);
    },
  );

  test(
    'V3 API import carries read-only diagnostics and graph extension metadata',
    () async {
      final graph = _graph(readOnly: true);
      final graphJson = graph.toJson();
      final extensionDiagnostics = <String, dynamic>{
        'manifest': {
          'document_schema_version': 1,
          'required_capabilities': ['typed-values-v1', 'graph-document-v1'],
          'optional_capabilities': ['future-display-v2'],
        },
        'opaque_modules': [
          {'id': 0x7000, 'version': 4, 'size': 5},
        ],
      };
      backend.importReply = {
        'success': true,
        'data': {
          'format_version': 3,
          'is_new_format': true,
          'mode': FppxService.modeNodeEditor,
          'read_only': true,
          'format_extensions': extensionDiagnostics,
          'graph': graphJson,
        },
      };

      final imported = await service.importFile('/source/opaque.fppx');
      expect(imported.success, isTrue);
      expect(imported.formatVersion, 3);
      expect(imported.readOnly, isTrue);
      expect(imported.formatExtensions, extensionDiagnostics);
      expect(imported.isReadOnlyDocument, isTrue);
      expect(imported.graph!.toJson(), graphJson);
      expect(imported.graph!.connections.single.id, 'stable-edge-identity');
      expect(imported.graph!.connections.single.fromPort, 'out');
      expect(imported.graph!.connections.single.order, 3);
      expect(imported.graph!.nodes.first.extraFields['node_vendor'], {
        'rank': 9,
        'flags': [true, null, 'future'],
      });
      expect(
        imported.graph!.logicBlocks.single.unknownTypeName,
        'futureRetryPolicy',
      );
      expect(imported.graph!.nodes.last.unknownTypeName, 'futureNodeKind');
      expect(
        imported.graph!.nodes.last.rawTypeId,
        '340282366920938463463374607431768211455',
      );
      expect(
        imported.graph!.extraFields['producer_extra'],
        graph.extraFields['producer_extra'],
      );

      final copied = imported.graph!.copyWith(nodes: imported.graph!.nodes);
      expect(copied.extraFields, imported.graph!.extraFields);
      expect(copied.deepCopy().toJson(), graphJson);

      final resave = await service.exportGraph(
        imported.graph!,
        '/tmp/should-not-reexport.fppx',
        description: 'opaque source stays original',
        newFormat: true,
      );
      expect(resave.success, isFalse);
      expect(resave.error, contains('read-only'));
      expect(
        backend.exportCalls,
        0,
        reason: 'read-only documents are rejected before native export',
      );
      expect(backend.lastGraph, isNull);
    },
  );

  test(
    'V3 quick import reports fields that cannot survive typed GUI conversion',
    () async {
      Future<FppxImportResult> importItems(
        List<Map<String, dynamic>> items,
      ) async {
        backend.importReply = {
          'success': true,
          'data': {
            'format_version': 3,
            'is_new_format': true,
            'mode': FppxService.modeQuick,
            'quick_items': items,
          },
        };
        return service.importFile('/source/quick.fppx');
      }

      final known = await importItems([
        {
          'key': 'bitrate',
          'params': {'crf': 22, 'bitrate': 0},
          'enabled': true,
          'title': 'Quality',
          'title_zh': '质量',
          'title_en': 'Quality',
        },
      ]);
      expect(known.success, isTrue);
      expect(known.quickImportIssue, isNull);

      final unknownKey = await importItems([
        {
          'key': 'future_transform',
          'params': {'mode': 'new'},
          'enabled': true,
        },
      ]);
      expect(unknownKey.quickImportIssue, isNotNull);

      final unknownField = await importItems([
        {
          'key': 'bitrate',
          'params': {'crf': 22},
          'enabled': true,
          'future_flag': 1,
        },
      ]);
      expect(unknownField.quickImportIssue, isNotNull);

      final unknownParameter = await importItems([
        {
          'key': 'bitrate',
          'params': {'crf': 22, 'future_rate_policy': 'v2'},
          'enabled': true,
        },
      ]);
      expect(unknownParameter.quickImportIssue, isNotNull);

      final repeatedKey = await importItems([
        {
          'key': 'bitrate',
          'params': {'crf': 22},
          'enabled': true,
        },
        {
          'key': 'bitrate',
          'params': {'crf': 23},
          'enabled': true,
        },
      ]);
      expect(repeatedKey.quickImportIssue, isNotNull);
    },
  );

  test(
    'unknown execution semantics remain structurally saveable but not runnable',
    () {
      final graph = _graph();
      expect(GraphExecutor.validateDocument(graph), isEmpty);
      expect(GraphExecutor.validateGraph(graph), isNotEmpty);
      expect(GraphExecutor.resolvePlans(graph), isEmpty);

      final unknownCondition = PipelineGraph(
        nodes: [
          PipelineNode(id: 'start', type: PipelineStepType.start),
          PipelineNode(id: 'output', type: PipelineStepType.output),
        ],
        connections: [
          PipelineConnection(
            id: 'edge',
            fromNodeId: 'start',
            toNodeId: 'output',
          ),
        ],
        logicBlocks: [
          LogicBlock(
            id: 'condition',
            type: LogicBlockType.condition,
            params: {
              'condField': 'futureMetadata',
              'condOp': 'futureComparison',
            },
          ),
        ],
      );
      expect(GraphExecutor.validateDocument(unknownCondition), isEmpty);
      expect(GraphExecutor.validateGraph(unknownCondition), isNotEmpty);
      expect(GraphExecutor.resolvePlans(unknownCondition), isEmpty);
    },
  );
}
