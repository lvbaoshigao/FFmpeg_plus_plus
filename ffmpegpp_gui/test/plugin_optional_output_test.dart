import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_execution.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/plugins/plugin_node_catalog.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/graph_executor.dart';
import 'package:ffmpegpp_gui/widgets/task_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'plugin_node_test.dart' as fixture;

const _none = {
  'output': {'status': 'none', 'reason': 'No matching samples'},
};

class _MemoryConfig extends ConfigService {
  @override
  Future<void> saveTaskHistory(List<Map<String, dynamic>> entries) async {}
}

class _State extends AppState {
  _State(this.manager);
  final PluginManager manager;
  final memory = _MemoryConfig();
  final probeTaskIds = <String>[];
  Future<void> Function()? beforeProbe;
  @override
  Future<Map<String, dynamic>?> probePluginFileMetadata(
    String path, {
    required String taskId,
  }) async {
    probeTaskIds.add(taskId);
    await beforeProbe?.call();
    return super.probePluginFileMetadata(path, taskId: taskId);
  }

  @override
  PluginManager get plugins => manager;
  @override
  ConfigService get configService => memory;
}

class _Harness {
  _Harness(this.root, this.manifest, this.manager, this.state);
  final Directory root;
  final PluginManifest manifest;
  final PluginManager manager;
  final _State state;
  final requests = <Map<String, dynamic>>[];
  final results = <Map<String, dynamic>>[_none];
  Future<void> Function()? beforeResult;
  String get input => '${root.path}/source.wav';
  String get output => '${root.path}/output.wav';

  static Future<_Harness> create({bool optional = true}) async {
    final root = await Directory.systemTemp.createTemp('fpp-optional-');
    final raw = fixture.fixture().toJson();
    if (optional) {
      (raw['Node_info'] as List).single['output_policy'] = 'optional';
    }
    final manifest = PluginManifest.fromJson(raw);
    late _Harness harness;
    final manager = PluginManager(
      root: Directory('${root.path}/plugins'),
      appVersion: '6.0.0-beta2',
      runtime: CallbackPluginRuntime((path, entry, request, limits) async {
        if (entry == 'Basic_info') return manifest.basicInfo.toJson();
        if (entry == 'Node_info') {
          return {
            'nodes': manifest.nodes.map((node) => node.toJson()).toList(),
          };
        }
        if (entry != 'Node_execute') {
          throw StateError('Unexpected entry: $entry');
        }
        harness.requests.add(PipelineNode.deepCopyMap(request));
        await harness.beforeResult?.call();
        return harness.results.length == 1
            ? harness.results.single
            : harness.results.removeAt(0);
      }),
    );
    final state = _State(manager);
    harness = _Harness(root, manifest, manager, state);
    addTearDown(() async {
      state.dispose();
      manager.dispose();
      PluginNodeCatalog.instance.clear();
      await root.delete(recursive: true);
    });
    await manager.initialize();
    final bytes = utf8.encode(jsonEncode(manifest.toJson()));
    final archive = Archive()
      ..addFile(ArchiveFile('manifest.json', bytes.length, bytes))
      ..addFile(ArchiveFile('plugin.wasm', 8, [0, 97, 115, 109, 1, 0, 0, 0]));
    await manager.installPackage(
      Uint8List.fromList(ZipEncoder().encode(archive)),
    );
    await manager.setFeatureEnabled(true);
    await manager.setEnabled(manifest.id, true);
    state.config
      ..pluginsEnabled = true
      ..language = 'en';
    await File(harness.input).writeAsBytes([1, 2, 3]);
    return harness;
  }

  BackendCall call({
    String id = 'plugin',
    String? inputPath,
    String? outputPath,
    List<String> dependencies = const [],
    bool terminal = true,
  }) {
    final graph = fixture.graphFor(fixture.pluginNode(manifest));
    final call = GraphExecutor.buildBackendCalls(
      GraphExecutor.resolvePlans(graph).single,
      inputPath ?? input,
      outputPath ?? output,
    )!.firstWhere((call) => call.action == '_plugin');
    call.producerId = id;
    call.dependencyIds = dependencies;
    call.terminalOutput = terminal;
    return call;
  }

  Future<TaskInfo> run(List<BackendCall> calls, {TaskInfo? restored}) async {
    state.addTaskForTest(
      restored?.copyWith(status: TaskStatus.pending, pipelineCalls: calls) ??
          TaskInfo(
            id: 'optional',
            videoId: '',
            filename: 'source.wav',
            inputPath: input,
            outputPath: output,
            config: TranscodeConfig(),
            pipelineCalls: calls,
          ),
    );
    final done = Completer<void>();
    void onChange() {
      if (!state.processing &&
          state.tasks.single.status != TaskStatus.pending &&
          !done.isCompleted) {
        done.complete();
      }
    }

    state.addListener(onChange);
    try {
      await state.processNextTask();
      await done.future.timeout(const Duration(seconds: 10));
    } finally {
      state.removeListener(onChange);
    }
    return state.tasks.single;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'FFmpeg resource budget advertisements preserve bounded values and old backends',
    () {
      Map<String, dynamic> response([dynamic limits]) => {
        'success': true,
        'data': {
          'available': true,
          'ffmpeg': {
            'api_version': 1,
            'max_arguments': 128,
            'max_argument_bytes': 8192,
            'max_total_argument_bytes': 32768,
            'options': <String>[],
            'filters': <String>[],
            if (limits != null) 'resource_limits': limits,
          },
        },
      };
      final old = PluginExecutionCapabilities.fromBackendResponse(response());
      expect(old.supportsFfmpeg, isTrue);
      expect(old.toRequestHost()['ffmpeg'], isNot(contains('resource_limits')));
      final limits = {
        'max_wall_time_sec': 600,
        'max_output_bytes': 512 * 1024 * 1024,
        'max_buffered_media_bytes': 256 * 1024 * 1024,
      };
      final caps = PluginExecutionCapabilities.fromBackendResponse(
        response(limits),
      );
      expect(caps.supportsFfmpeg, isTrue);
      expect(caps.toRequestHost()['ffmpeg']['resource_limits'], limits);
      // Neither the discovery source nor a previous guest request can mutate it.
      limits['max_wall_time_sec'] = 1;
      final advertised =
          caps.toRequestHost()['ffmpeg']['resource_limits'] as Map;
      advertised['max_output_bytes'] = 1;
      expect(caps.toRequestHost()['ffmpeg']['resource_limits'], {
        'max_wall_time_sec': 600,
        'max_output_bytes': 512 * 1024 * 1024,
        'max_buffered_media_bytes': 256 * 1024 * 1024,
      });
      final reduced = PluginExecutionCapabilities.fromBackendResponse(
        response({
          'max_wall_time_sec': 60,
          'max_output_bytes': 1024,
          'max_buffered_media_bytes': 1,
        }),
      );
      expect(reduced.supportsFfmpeg, isTrue);
      expect(
        reduced
            .toRequestHost()['ffmpeg']['resource_limits']['max_wall_time_sec'],
        60,
      );
    },
  );

  test(
    'FFmpeg resource budget advertisements reject malformed and excessive limits',
    () {
      const limits = {
        'max_wall_time_sec': 600,
        'max_output_bytes': 536870912,
        'max_buffered_media_bytes': 268435456,
      };
      final malformed = <dynamic>[
        null,
        true,
        [],
        {},
        {...limits}..remove('max_output_bytes'),
        {...limits, 'unknown_limit': 1},
        for (final key in limits.keys)
          for (final bad in <dynamic>[
            -1,
            0,
            1.0,
            '1',
            true,
            null,
            limits[key]! + 1,
          ])
            {...limits, key: bad},
      ];
      for (final value in malformed) {
        final caps = PluginExecutionCapabilities.fromBackendResponse({
          'success': true,
          'data': {
            'available': true,
            'ffmpeg': {
              'api_version': 1,
              'max_arguments': 128,
              'max_argument_bytes': 8192,
              'max_total_argument_bytes': 32768,
              'options': <String>[],
              'filters': <String>[],
              'resource_limits': value,
            },
          },
        });
        expect(caps.supportsFfmpeg, isFalse, reason: 'Rejected budget: $value');
        expect(
          caps.toRequestHost()['operations'],
          isNot(contains('ffmpeg.execute')),
        );
      }
    },
  );

  test('none protocol accepts only declared exact explicit result', () {
    expect(
      pluginNoOutputReason(_none, outputPolicy: 'optional'),
      'No matching samples',
    );
    for (final result in <Map<String, dynamic>>[
      {},
      {'output': null},
      {
        'output': {'status': 'none'},
      },
      {
        'output': {'status': 'none', 'reason': ''},
      },
      {
        'output': {'status': 'none', 'reason': 'ok', 'path': '/tmp/x'},
      },
      {..._none, 'operation': 'media.copy'},
    ]) {
      if (result.isEmpty) {
        expect(pluginNoOutputReason(result, outputPolicy: 'optional'), isNull);
      } else {
        expect(
          () => pluginNoOutputReason(result, outputPolicy: 'optional'),
          throwsFormatException,
        );
      }
    }
    expect(
      () => pluginNoOutputReason(_none, outputPolicy: 'required'),
      throwsFormatException,
    );
  });

  test(
    'optional none stops dependent branch and preserves old target',
    () async {
      final h = await _Harness.create();
      await File(h.output).writeAsBytes([9, 9]);
      final downstream = '${h.root.path}/downstream.wav';
      final result = await h.run([
        h.call(terminal: false),
        BackendCall(
          action: '_file_copy',
          params: {'input': h.output, 'output': downstream},
          producerId: 'downstream',
          dependencyIds: ['plugin'],
          terminalOutput: true,
        ),
      ]);
      expect(result.status, TaskStatus.completed, reason: result.error);
      expect(result.outputOutcome, TaskOutputOutcome.none);
      expect(result.outputReason, 'No matching samples');
      expect(result.outputSize, isNull);
      expect(await File(h.output).readAsBytes(), [9, 9]);
      expect(await File(downstream).exists(), isFalse);
      expect(h.requests, hasLength(1));
      expect(
        TaskInfo.fromJson(result.toJson()).outputOutcome,
        TaskOutputOutcome.none,
      );
    },
  );

  test(
    'independent terminal output wins over another no-output branch',
    () async {
      final h = await _Harness.create();
      h.results.add({'operation': 'media.copy'});
      final other = '${h.root.path}/other.wav';
      final result = await h.run([
        h.call(),
        h.call(id: 'other', outputPath: other),
      ]);
      expect(result.status, TaskStatus.completed, reason: result.error);
      expect(result.outputOutcome, TaskOutputOutcome.produced);
      expect(result.outputPath, other);
      expect(result.outputSize, 3);
      expect(await File(other).readAsBytes(), [1, 2, 3]);
    },
  );

  test(
    'a new run clears a previous produced size and no-output reason',
    () async {
      final h = await _Harness.create();
      h.results[0] = {'operation': 'media.copy'};
      final produced = await h.run([h.call()]);
      expect(produced.outputOutcome, TaskOutputOutcome.produced);
      expect(produced.outputSize, 3);
      h.state.removeTask(produced.id);
      h.results[0] = _none;
      final none = await h.run([h.call()], restored: produced);
      expect(none.outputOutcome, TaskOutputOutcome.none);
      expect(none.outputSize, isNull);
      expect(await File(h.output).readAsBytes(), [1, 2, 3]);
      h.state.removeTask(none.id);
      h.results[0] = {'operation': 'media.copy'};
      final again = await h.run([h.call()], restored: none);
      expect(again.outputOutcome, TaskOutputOutcome.produced);
      expect(again.outputReason, isNull);
    },
  );

  test(
    'execution context retains source and refreshes the current chained input',
    () async {
      final h = await _Harness.create();
      h.results[0] = {'operation': 'media.copy'};
      final intermediate = '${h.root.path}/intermediate.wav';
      final result = await h.run([
        h.call(outputPath: intermediate, terminal: false),
        h.call(id: 'next', inputPath: intermediate, dependencies: ['plugin']),
      ]);
      expect(result.status, TaskStatus.completed, reason: result.error);
      final context = h.requests.last['file_context'] as Map;
      expect(context['source']['name'], 'source.wav');
      expect(context['input']['name'], 'intermediate.wav');
      expect(context['input']['size_bytes'], 3);
      expect(h.state.probeTaskIds, everyElement('optional'));
      expect(context.toString(), isNot(contains(h.root.path)));
      expect(h.requests.last['params'], isNot(contains('file_context')));
    },
  );

  test('legacy calls without IDs infer no-output file dependencies', () async {
    final h = await _Harness.create();
    final first = h.call(terminal: false)..producerId = null;
    final downstream = '${h.root.path}/legacy.wav';
    final result = await h.run([
      first,
      BackendCall(
        action: '_file_copy',
        params: {'input': h.output, 'output': downstream},
      ),
    ]);
    expect(result.outputOutcome, TaskOutputOutcome.none);
    expect(await File(downstream).exists(), isFalse);
  });

  test(
    'legacy loop intermediates do not turn a final none into produced',
    () async {
      final h = await _Harness.create();
      h.results
        ..clear()
        ..addAll([
          {'operation': 'media.copy'},
          {'operation': 'media.copy'},
          _none,
        ]);
      final intermediate = '${h.root.path}/intermediate.wav';
      final first = h.call(outputPath: intermediate, terminal: false)
        ..producerId = null
        ..loopCount = 2
        ..blockId = 'old-loop';
      final last = h.call(id: 'last', inputPath: intermediate, terminal: false)
        ..producerId = null;
      final result = await h.run([first, last]);
      expect(result.status, TaskStatus.completed, reason: result.error);
      expect(result.outputOutcome, TaskOutputOutcome.none);
      expect(result.outputSize, isNull);
      expect(h.requests, hasLength(3));
      expect(
        await File('${h.root.path}/intermediate_loop_1.wav').exists(),
        isFalse,
      );
    },
  );

  test('required none and missing input are failures', () async {
    final required = await _Harness.create(optional: false);
    final failure = await required.run([required.call()]);
    expect(failure.status, TaskStatus.failed);
    final missing = await _Harness.create();
    await File(missing.input).delete();
    final missingResult = await missing.run([missing.call()]);
    expect(missingResult.status, TaskStatus.failed);
    expect(missing.requests, isEmpty);
  });

  test(
    'empty produced file fails instead of reusing old destination',
    () async {
      final h = await _Harness.create();
      h.results[0] = {'operation': 'media.copy'};
      await File(h.input).writeAsBytes([]);
      await File(h.output).writeAsBytes([9]);
      final result = await h.run([h.call()]);
      expect(result.status, TaskStatus.failed);
      expect(await File(h.output).readAsBytes(), [9]);
      expect(
        await h.root
            .list()
            .where((entry) => entry.path.contains('.ffmpegpp-plugin-'))
            .length,
        0,
      );
    },
  );

  test('retry can finish none without reading previous output', () async {
    final h = await _Harness.create();
    h.results.insert(0, {'error': 'temporary'});
    await File(h.output).writeAsBytes([9]);
    final call = h.call()..retries = 1;
    final result = await h.run([call]);
    expect(result.status, TaskStatus.completed, reason: result.error);
    expect(result.outputOutcome, TaskOutputOutcome.none);
    expect(result.outputSize, isNull);
    expect(h.requests, hasLength(2));
  });

  test(
    'accumulate stops after none while independent iterations continue',
    () async {
      final accumulated = await _Harness.create();
      final call = accumulated.call()
        ..loopCount = 3
        ..blockId = 'loop'
        ..accumulate = true;
      final result = await accumulated.run([call]);
      expect(result.status, TaskStatus.completed, reason: result.error);
      expect(result.outputOutcome, TaskOutputOutcome.none);
      expect(accumulated.requests, hasLength(1));
      final independent = await _Harness.create();
      independent.results.add({'operation': 'media.copy'});
      final independentResult = await independent.run([
        independent.call()
          ..loopCount = 3
          ..blockId = 'loop',
      ]);
      expect(independentResult.outputOutcome, TaskOutputOutcome.produced);
      expect(independent.requests, hasLength(3));
    },
  );

  test(
    'accumulated later none preserves only a file produced in this run',
    () async {
      final h = await _Harness.create();
      h.results
        ..clear()
        ..addAll([
          {'operation': 'media.copy'},
          _none,
        ]);
      await File(h.output).writeAsBytes([9]);
      final result = await h.run([
        h.call()
          ..loopCount = 3
          ..blockId = 'loop'
          ..accumulate = true,
      ]);
      expect(result.status, TaskStatus.completed, reason: result.error);
      expect(result.outputOutcome, TaskOutputOutcome.produced);
      expect(result.outputPath, '${h.root.path}/output_loop_1.wav');
      expect(result.outputSize, 3);
      expect(await File(result.outputPath).readAsBytes(), [1, 2, 3]);
      expect(await File(h.output).readAsBytes(), [9]);
      expect(await File('${h.root.path}/output_loop_2.wav').exists(), isFalse);
      expect(h.requests, hasLength(2));
      expect(
        h.requests.last['file_context']['input']['name'],
        'output_loop_1.wav',
      );
    },
  );

  test(
    'cancelling during metadata probe keeps its task identity and stops guest execution',
    () async {
      final h = await _Harness.create();
      final entered = Completer<void>();
      final release = Completer<void>();
      h.state.beforeProbe = () async {
        entered.complete();
        await release.future;
      };
      final running = h.run([h.call()]);
      await entered.future;
      expect(h.state.probeTaskIds, ['optional']);
      h.state.cancelTask('optional');
      expect(h.state.isTaskRunActiveForTest('optional'), isTrue);
      release.complete();
      final result = await running;
      expect(result.status, TaskStatus.cancelled);
      expect(result.outputOutcome, TaskOutputOutcome.pending);
      expect(h.requests, isEmpty);
    },
  );

  test(
    'continued failure cannot become a successful none or reuse an old file',
    () async {
      final h = await _Harness.create();
      h.results[0] = {'error': 'failure'};
      await File(h.output).writeAsBytes([9]);
      final call = h.call(terminal: false)..errorPolicy = 'continue';
      final result = await h.run([
        call,
        h.call(
          id: 'dependent',
          inputPath: h.output,
          outputPath: '${h.root.path}/last.wav',
          dependencies: ['plugin'],
        ),
      ]);
      expect(result.status, TaskStatus.failed);
      expect(h.requests, hasLength(1));
      expect(await File('${h.root.path}/last.wav').exists(), isFalse);
    },
  );

  test(
    'cancellation does not publish pending guest none or old result',
    () async {
      final h = await _Harness.create();
      final entered = Completer<void>();
      final release = Completer<void>();
      h.beforeResult = () async {
        entered.complete();
        await release.future;
      };
      final running = h.run([h.call()]);
      await entered.future;
      h.state.cancelTask('optional');
      release.complete();
      final result = await running;
      expect(result.status, TaskStatus.cancelled);
      expect(result.outputOutcome, TaskOutputOutcome.pending);
      expect(result.outputReason, isNull);
    },
  );

  testWidgets('no-output completed card exposes reason and no open buttons', (
    tester,
  ) async {
    final pair = await tester.runAsync(() async {
      final h = await _Harness.create();
      return (h, await h.run([h.call()]));
    });
    final (h, result) = pair!;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: h.state,
        child: MaterialApp(
          home: Scaffold(body: TaskCard(task: result)),
        ),
      ),
    );
    expect(find.text('Completed (no output)'), findsWidgets);
    expect(find.text('No matching samples'), findsWidgets);
    // The input file may still be revealed; there is no output action.
    expect(
      find.byIcon(Icons.folder_open).evaluate().length,
      lessThanOrEqualTo(1),
    );
    expect(find.byIcon(Icons.open_in_new), findsNothing);
  });
}
