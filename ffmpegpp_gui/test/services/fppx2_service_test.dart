import 'dart:async';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/plugins/plugin_node_catalog.dart';
import 'package:ffmpegpp_gui/services/backend_client.dart';
import 'package:ffmpegpp_gui/services/diagnostic_trace.dart';
import 'package:ffmpegpp_gui/services/fppx2_service.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:flutter_test/flutter_test.dart';

class _FppxBackend extends BackendClient {
  _FppxBackend(DiagnosticTrace trace)
    : super(NativeProcessManager(), trace: trace);

  Future<Map<String, dynamic>> Function() reply = () async => {
    'success': true, 'data': {'format_version': 3},
  };
  bool? lastForce;
  String? lastPassword;
  int? lastMode;
  int? lastFormatVersion;
  bool legacy = false;

  @override
  Future<Map<String, dynamic>> fppxImport(
    String path, {
    bool force = false,
    String password = '',
  }) {
    lastForce = force;
    lastPassword = password;
    return reply();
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
  }) {
    lastMode = mode;
    lastFormatVersion = formatVersion;
    lastPassword = password;
    return reply();
  }

  @override
  Future<Map<String, dynamic>> fppxLegacyExport(
    String path, {
    required Map<String, dynamic> graph,
    required String description,
  }) {
    legacy = true;
    return reply();
  }
}

PluginManifest _pluginManifest({bool deny = false}) => PluginManifest.fromJson({
  'format_version': 1,
  'api_version': 1,
  'id': 'org.ffmpegpp.import',
  'app_version': '>=6.0.0-beta2 <7.0.0',
  'module': 'plugin.wasm',
  'Basic_info': {
    'Name': 'Import restriction fixture', 'Version': '1.0.0',
    'IsPreview': false, 'Summary': 'Import policy regression',
  },
  'Node_info': [{
    'id': 'transform', 'name': 'Transform', 'fun': '', 'IsLogic': false,
    'IO': {'inputs': 1, 'outputs': 1}, 'output_type': 'video',
    if (deny) 'connection_rules': {
      'upstream': {'deny': [{'builtin_type': 'start'}]},
    },
  }],
});

void main() {
  late List<String> messages;
  late DiagnosticTrace trace;
  late _FppxBackend backend;
  late FppxService service;
  final graph = PipelineGraph(
    nodes: [PipelineNode(id: 'private-node-id', type: PipelineStepType.start)],
    connections: [],
  );

  setUp(() {
    PluginNodeCatalog.instance.clear();
    messages = [];
    trace = DiagnosticTrace(messages.add)..setEnabled(true);
    backend = _FppxBackend(trace);
    service = FppxService(backend);
  });
  tearDown(() {
    PluginNodeCatalog.instance.clear();
    backend.dispose();
  });

  for (final version in [1, 2, 3]) {
    test('import exposes container version $version without changing graph metadata', () async {
      final document = graph.deepCopy()..extraFields['vendor'] = {'revision': 8};
      backend.reply = () async => {'success': true, 'data': {
        'format_version': version,
        'is_new_format': version > 1,
        'graph': document.toJson(),
      }};
      final result = await service.importFile('version.fppx');
      expect(result.formatVersion, version);
      expect(result.isNewFormat, version > 1);
      expect(result.graph!.toJson(), document.toJson());
    });
  }

  test('legacy and v2 responses without a version keep their compatibility defaults', () async {
    for (final modern in [false, true]) {
      backend.reply = () async => {'success': true, 'data': {'is_new_format': modern}};
      expect((await service.importFile('old.fppx')).formatVersion, modern ? 2 : 1);
    }
  });

  test('read-only extension diagnostics survive import as detached metadata', () async {
    final extensions = <String, dynamic>{
      'manifest': {'optional_capabilities': ['future-ui']},
      'opaque_modules': [{'id': 112, 'version': 4, 'size': 7}],
    };
    backend.reply = () async => {'success': true, 'data': {
      'format_version': 3, 'is_new_format': true, 'read_only': true,
      'format_extensions': extensions,
      'graph': {...graph.toJson(), '_fppx3_read_only': true},
    }};
    final result = await service.importFile('future.fppx');
    expect(result.readOnly, isTrue);
    expect(result.formatExtensions, extensions);
    extensions['manifest']['optional_capabilities'].add('later');
    expect(result.formatExtensions['manifest']['optional_capabilities'], ['future-ui']);
    for (final modern in [false, true]) {
      final exported = await service.exportGraph(result.graph!, 'future-copy.fppx',
          description: '', newFormat: modern);
      expect(exported.success, isFalse);
      expect(exported.error, contains('read-only'));
    }
    expect(backend.legacy, isFalse);
    expect(backend.lastMode, isNull);
  });

  for (final reportedVersion in [null, 2, 3]) {
    test('v3 exports require the backend to confirm version $reportedVersion', () async {
      backend.reply = () async => {'success': true, 'data': {
        if (reportedVersion != null) 'format_version': reportedVersion,
      }};
      final graphResult = await service.exportGraph(graph, 'graph.fppx',
          description: '', newFormat: true);
      final quickResult = await service.exportQuickItems('quick.fppx', description: '', items: []);
      expect(graphResult.success, reportedVersion == 3);
      expect(quickResult.success, reportedVersion == 3);
      if (reportedVersion != 3) {
        expect(graphResult.error, contains('Backend did not confirm V3'));
        expect(quickResult.error, contains('Backend did not confirm V3'));
      }
      // Explicit V2 and legacy retain their old unversioned response contract.
      expect((await service.exportGraph(graph, 'v2.fppx', description: '',
          newFormat: true, formatVersion: 2)).success, isTrue);
      expect((await service.exportGraph(graph, 'old.fppx', description: '',
          newFormat: false)).success, isTrue);
    });
  }

  test('v3 quick import rejects fields the typed application cannot retain', () {
    FppxImportResult quick(List<Map<String, dynamic>> items, {int version = 3}) =>
        FppxImportResult(success: true, formatVersion: version,
            mode: FppxService.modeQuick, quickItems: items);
    final known = <String, dynamic>{'key': 'bitrate', 'params': {'bitrate': 192},
      'title': 'Original title', 'enabled': false};
    expect(quick([known]).quickImportIssue, isNull);
    expect(quick([{'key': 'future', 'params': {}}]).quickImportIssue, contains('Unsupported quick item'));
    expect(quick([{...known, 'future': true}]).quickImportIssue, contains('Unsupported quick fields'));
    expect(quick([{...known, 'params': {'future': true}}]).quickImportIssue, contains('Unsupported quick parameters'));
    expect(quick([known, known]).quickImportIssue, contains('Repeated'));
    expect(quick([{...known, 'params': []}]).quickImportIssue, contains('Invalid'));
    expect(quick([{'key': 'future'}], version: 2).quickImportIssue, isNull);
  });

  test('current exports explicitly select v3 while v2 and legacy remain opt-in', () async {
    await service.exportGraph(graph, 'current.fppx', description: '', newFormat: true);
    expect(backend.lastFormatVersion, 3);
    await service.exportQuickItems('quick.fppx', description: '', items: []);
    expect(backend.lastFormatVersion, 3);
    await service.exportGraph(graph, 'v2.fppx', description: '', newFormat: true,
        formatVersion: 2);
    expect(backend.lastFormatVersion, 2);
    await service.exportGraph(graph, 'legacy.fppx', description: '', newFormat: false);
    expect(backend.legacy, isTrue);
  });

  for (final mode in ['live-deny', 'snapshot-deny', 'missing-plugin']) {
    test('import preserves graph and uses only enabled policy: $mode', () async {
      final snapshot = _pluginManifest(deny: mode != 'live-deny');
      if (mode != 'missing-plugin') {
        PluginNodeCatalog.instance.replaceAll([
          _pluginManifest(deny: mode == 'live-deny'),
        ]);
      }
      final imported = PipelineGraph(nodes: [
        PipelineNode(id: 's', type: PipelineStepType.start),
        PipelineNode(id: 'p', type: PipelineStepType.plugin,
          params: PipelineNode.pluginParams(pluginId: snapshot.id,
            pluginVersion: snapshot.version, definition: snapshot.nodes.single)),
      ], connections: [PipelineConnection(id: 'c', fromNodeId: 's', toNodeId: 'p')]);
      backend.reply = () async => {'success': true, 'data': {
        'graph': imported.toJson(), 'warnings': ['native-warning'],
      }};
      final result = await service.importFile('fixture.fppx');
      expect(result.success, isTrue);
      expect(result.graph!.toJson(), imported.toJson());
      expect(result.warnings.first, 'native-warning');
      expect(result.warnings.length, mode == 'live-deny' ? 2 : 1);
      if (mode == 'live-deny') {
        expect(result.warnings.last, contains('当前启用插件禁止连接'));
      }
    });
  }

  test('imports model semantics and safe counts from backend trace', () async {
    backend.reply = () async => {
      'success': true,
      'data': {
        'graph': graph.toJson(),
        'mode': FppxService.modeNodeEditor,
        'is_new_format': true,
        'description': 'private-description',
        'encrypted': true,
        'forced': true,
        'unknown_type_ids': ['private-type-id'],
        'warnings': ['private-warning'],
      },
    };
    final result = await service.importFile(
      'private-path',
      force: true,
      password: 'private-password',
    );
    expect(result.success, isTrue);
    expect(result.graph!.nodes.single.id, 'private-node-id');
    expect(result.description, 'private-description');
    expect(backend.lastPassword, 'private-password');
    final start = messages.singleWhere(
      (m) => m.startsWith('fppx.import.start '),
    );
    final done = messages.singleWhere(
      (m) => m.startsWith('fppx.import.result '),
    );
    expect(
      RegExp(r'opId=(\d+)').firstMatch(done)!.group(1),
      RegExp(r'opId=(\d+)').firstMatch(start)!.group(1),
    );
    for (final field in [
      'mode=1',
      'newFormat=true',
      'encrypted=true',
      'forced=true',
      'unknownCount=1',
      'nodeCount=1',
      'warningCount=1',
      'errorCount=0',
    ]) {
      expect(done, contains(field));
    }
    expect(messages.join(' '), isNot(contains('private-')));
  });

  test(
    'reports password challenge without recording password or raw errors',
    () async {
      backend.reply = () async => {
        'success': false,
        'data': {
          'need_password': true,
          'warnings': ['private-warning'],
        },
      };
      final result = await service.importFile('private-path');
      expect(result.needsPassword, isTrue);
      expect(result.error, isNull);
      expect(messages.last, contains('needPassword=true'));
      expect(messages.last, contains('failureKind=password_required'));
      expect(messages.join(' '), isNot(contains('private-')));
    },
  );

  test(
    'reports force confirmation using counts without unknown node ids',
    () async {
      backend.reply = () async => {
        'success': true,
        'data': {
          'unknown_type_ids': ['private-type-id'],
        },
      };
      final result = await service.importFile('private-path');
      expect(result.needsForceConfirm, isTrue);
      expect(messages.last, contains('unknownCount=1'));
      expect(messages.last, contains('failureKind=unknown_nodes'));
      expect(messages.join(' '), isNot(contains('private-')));
    },
  );

  test(
    'classifies graph parse validation failure and preserves return model',
    () async {
      backend.reply = () async => {
        'success': true,
        'data': {
          'graph': {'nodes': 'private-invalid-graph'},
        },
      };
      final result = await service.importFile('private-path');
      expect(result.success, isFalse);
      expect(result.error, '节点图数据解析失败');
      expect(messages, contains(contains('failureKind=graph_parse_failed')));
      expect(messages.last, contains('success=false'));
      expect(messages.join(' '), isNot(contains('private-')));
    },
  );

  test(
    'pairs graph and quick exports with fixed mode and validation counts',
    () async {
      backend.reply = () async => {
        'success': false,
        'error': 'private-backend-error',
        'data': {
          'errors': ['private-validation-error'],
          'warnings': ['private-warning'],
        },
      };
      final graphResult = await service.exportGraph(
        graph,
        'private-path',
        description: 'private-description',
        newFormat: false,
      );
      expect(backend.legacy, isTrue);
      expect(graphResult.error, 'private-backend-error');
      final quickResult = await service.exportQuickItems(
        'private-path',
        description: 'private-description',
        items: [
          {'argument': 'private-value'},
        ],
        encrypted: true,
        password: 'private-password',
      );
      expect(backend.lastMode, FppxService.modeQuick);
      expect(quickResult.errors, ['private-validation-error']);
      final graphDone = messages.singleWhere(
        (m) => m.startsWith('fppx.export_graph.result '),
      );
      final quickDone = messages.singleWhere(
        (m) => m.startsWith('fppx.export_quick.result '),
      );
      expect(graphDone, contains('mode=1'));
      expect(graphDone, contains('newFormat=false'));
      expect(graphDone, contains('nodeCount=1'));
      expect(quickDone, contains('mode=2'));
      expect(quickDone, contains('itemCount=1'));
      expect(quickDone, contains('encrypted=true'));
      expect(quickDone, contains('warningCount=1'));
      expect(quickDone, contains('errorCount=1'));
      expect(quickDone, contains('failureKind=validation_failed'));
      expect(messages.join(' '), isNot(contains('private-')));
    },
  );

  test(
    'records malformed response and thrown failures without wrapping them',
    () async {
      backend.reply = () async => {
        'success': true,
        'data': 'private-invalid-data',
      };
      await expectLater(
        service.importFile('private-path'),
        throwsA(isA<TypeError>()),
      );
      expect(messages.last, contains('failureKind=malformed_response'));
      final failure = StateError('private-transport-error');
      backend.reply = () => Future.error(failure);
      await expectLater(
        service.exportQuickItems('private-path', description: '', items: []),
        throwsA(same(failure)),
      );
      expect(messages.last, contains('failureKind=transport_failure'));
      expect(messages.join(' '), isNot(contains('private-')));
    },
  );

  test(
    'suppresses late import results across disable cycles and disposal',
    () async {
      final pending = Completer<Map<String, dynamic>>();
      backend.reply = () => pending.future;
      final result = service.importFile('private-path');
      trace.setEnabled(false);
      trace.setEnabled(true);
      final count = messages.length;
      pending.complete({'success': true});
      expect((await result).success, isTrue);
      backend.dispose();
      backend.reply = () async => {'success': true};
      expect((await service.importFile('private-path')).success, isTrue);
      expect(messages, hasLength(count));
    },
  );

  test('disabled diagnostics retain normal result models', () async {
    trace.setEnabled(false);
    backend.reply = () async => {'success': true, 'data': {'format_version': 3}};
    expect((await service.importFile('private-path')).success, isTrue);
    expect(
      (await service.exportQuickItems(
        'private-path',
        description: '',
        items: [],
      )).success,
      isTrue,
    );
    expect(messages, isEmpty);
  });
}
