import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_node_catalog.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/graph_executor.dart';
import 'package:flutter_test/flutter_test.dart';

import 'plugin_node_test.dart' as fixture;

class _MemoryConfig extends ConfigService {
  @override
  Future<void> saveTaskHistory(List<Map<String, dynamic>> entries) async {}
}

class _State extends AppState {
  _State(this.manager);

  final PluginManager manager;
  final _memory = _MemoryConfig();

  @override
  PluginManager get plugins => manager;

  @override
  ConfigService get configService => _memory;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'compiled plugin calls execute through AppState after persistence',
    () async {
      final root = await Directory.systemTemp.createTemp('fpp-plugin-task-');
      final manifest = fixture.fixture();
      final invocations = <Map<String, dynamic>>[];
      final manager = PluginManager(
        root: Directory('${root.path}/plugins'),
        appVersion: '6.0.0-beta2',
        runtime: CallbackPluginRuntime((path, entry, request, limits) async {
          switch (entry) {
            case 'Basic_info':
              return manifest.basicInfo.toJson();
            case 'Node_info':
              return {
                'nodes': manifest.nodes.map((node) => node.toJson()).toList(),
              };
            case 'Node_execute':
              invocations.add(PipelineNode.deepCopyMap(request));
              return {'operation': 'media.copy'};
            default:
              throw StateError('Unexpected plugin entry: $entry');
          }
        }),
      );
      final state = _State(manager);
      addTearDown(() async {
        state.dispose();
        manager.dispose();
        PluginNodeCatalog.instance.clear();
        await root.delete(recursive: true);
      });
      PluginNodeCatalog.instance.clear();
      await manager.initialize();
      final manifestBytes = utf8.encode(jsonEncode(manifest.toJson()));
      final archive = Archive()
        ..addFile(
          ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
        )
        ..addFile(ArchiveFile('plugin.wasm', 8, [0, 97, 115, 109, 1, 0, 0, 0]));
      await manager.installPackage(
        Uint8List.fromList(ZipEncoder().encode(archive)),
      );
      await manager.setFeatureEnabled(true);
      await manager.setEnabled(manifest.id, true);
      expect(manager.isActive(manifest.id), isTrue);
      state.config
        ..pluginsEnabled = true
        ..language = 'en';

      final input = File('${root.path}/input.wav');
      final output = File('${root.path}/output.wav');
      final inputBytes = [82, 73, 70, 70, 0, 1, 2, 3];
      await input.writeAsBytes(inputBytes);
      final graph = fixture.graphFor(fixture.pluginNode(manifest));
      expect(GraphExecutor.validateGraph(graph), isEmpty);
      final calls = GraphExecutor.buildBackendCalls(
        GraphExecutor.resolvePlans(graph).single,
        input.path,
        output.path,
      );
      expect(calls, isNotNull);
      // Exercise the same JSON boundary as persisted task history, using the
      // compiler's actual payload rather than a hand-built execution call.
      final restoredCalls = [
        for (final call in calls!)
          BackendCall.fromJson(
            Map<String, dynamic>.from(
              jsonDecode(jsonEncode(call.toJson())) as Map,
            ),
          ),
      ];
      state.addTaskForTest(
        TaskInfo(
          id: 'compiled-plugin',
          videoId: '',
          filename: 'input.wav',
          inputPath: input.path,
          outputPath: output.path,
          config: TranscodeConfig(),
          pipelineCalls: restoredCalls,
          command: const ['retained execution log'],
        ),
      );
      final finished = Completer<void>();
      void onChange() {
        if (!state.processing &&
            state.tasks.single.status != TaskStatus.pending &&
            !finished.isCompleted) {
          finished.complete();
        }
      }

      state.addListener(onChange);
      try {
        await state.processNextTask();
        await finished.future.timeout(const Duration(seconds: 5));
      } finally {
        state.removeListener(onChange);
      }

      expect(
        state.tasks.single.status,
        TaskStatus.completed,
        reason: state.tasks.single.error,
      );
      expect(invocations, hasLength(1));
      final invocation = invocations.single;
      expect(
        invocation['file_context']['input']['size_bytes'],
        inputBytes.length,
      );
      expect(invocation['file_context']['input']['name'], 'input.wav');
      expect(invocation['file_context'].toString(), isNot(contains(root.path)));
      expect(invocation['settings'], isA<Map>());
      final host = Map<String, dynamic>.from(invocation['host'] as Map);
      expect(
        host['capabilities'],
        containsAll(['file_context.v1', 'optional_output.v1']),
      );
      invocation.remove('settings');
      invocation.remove('file_context');
      host.remove('capabilities');
      host.remove('file_context');
      host.remove('optional_output');
      host.remove('settings');
      invocation['host'] = host;
      expect(invocations, [
        {
          'api_version': 1,
          'plugin_id': manifest.id,
          'node_id': manifest.nodes.single.id,
          'schema_version': manifest.nodes.single.schemaVersion,
          'params': {'gain': -3},
          'media_type': 'audio',
          'input_media_type': 'audio',
          'output_media_type': 'audio',
          'host': {
            'api_version': 1,
            'language': 'en',
            'locale': 'en',
            'operations': [
              'media.copy',
              'audio.volume',
              'video.flip',
              'video.scale',
            ],
          },
        },
      ]);
      expect(await output.readAsBytes(), inputBytes);
    },
  );

  test(
    'MCP exposes only live plugin identities with connection metadata',
    () async {
      HttpOverrides.global = null;
      final state = AppState();
      final manifest = fixture.fixture();
      PluginNodeCatalog.instance.replaceAll([manifest]);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      state.mcpBindForTest = (_, _) async => server;
      state.config
        ..mcpHost = '127.0.0.1'
        ..pluginsEnabled = true;
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await state.stopMcpServer();
        state.dispose();
        PluginNodeCatalog.instance.clear();
      });
      expect(await state.startMcpServer(), isTrue);
      Future<List<dynamic>> types([String tool = 'get_node_types']) async {
        final request = await client.post('127.0.0.1', server.port, '/');
        request.headers.contentType = ContentType.json;
        request.write(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'tools/call',
            'params': {'name': tool, 'arguments': <String, dynamic>{}},
          }),
        );
        final response = await request.close().timeout(
          const Duration(seconds: 5),
        );
        expect(response.statusCode, HttpStatus.ok);
        final rpc = jsonDecode(await utf8.decoder.bind(response).join()) as Map;
        return jsonDecode(rpc['result']['content'].single['text'] as String)
            as List;
      }

      final live = await types();
      expect(
        live.where(
          (entry) => entry['name'] == 'plugin' || entry['name'] == 'unknown',
        ),
        isEmpty,
      );
      final node =
          live.singleWhere(
                (entry) =>
                    entry['name'] ==
                    'plugin:${manifest.id}/${manifest.nodes.single.id}',
              )
              as Map;
      expect(node['input_types'], manifest.nodes.single.inputTypes);
      expect(node['output_type'], manifest.nodes.single.outputType);
      expect(node['category'], 'transform');
      state.addTaskForTest(
        TaskInfo(
          id: 'none',
          videoId: '',
          filename: 'source.wav',
          inputPath: '/input.wav',
          outputPath: '/old-output.wav',
          config: TranscodeConfig(),
          status: TaskStatus.completed,
          outputOutcome: TaskOutputOutcome.none,
          outputReason: 'No match',
        ),
      );
      final tasks = await types('list_tasks');
      expect(tasks.single['output_outcome'], 'none');
      expect(tasks.single['output_reason'], 'No match');
      state.config.pluginsEnabled = false;
      expect(
        (await types()).where(
          (entry) => (entry['name'] as String).startsWith('plugin:'),
        ),
        isEmpty,
      );
    },
  );
}
