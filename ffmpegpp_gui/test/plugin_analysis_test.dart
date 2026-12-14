import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_analysis.dart';
import 'package:ffmpegpp_gui/plugins/plugin_execution.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/plugins/plugin_node_catalog.dart';
import 'package:ffmpegpp_gui/plugins/plugin_permissions.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/backend_client.dart';
import 'package:ffmpegpp_gui/services/native_bridge.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:ffmpegpp_gui/services/task_process_runner.dart';
import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> copy(Map value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
Matcher errorCode(String value) =>
    isA<PluginException>().having((e) => e.code, 'code', value);
Map<String, dynamic> analysisCapability() => copy({
  'api_version': 1,
  'analyzers': ['crop', 'loudness', 'silence'],
  'limits': Map<String, int>.of(PluginAnalysisCapabilities.maxima),
});
Map<String, dynamic> backendCapabilities({
  Object? analysis,
  bool ffmpeg = true,
}) => copy({
  'success': true,
  'data': {
    'available': true,
    'api_version': 1,
    'media_analysis': analysis ?? analysisCapability(),
    if (ffmpeg)
      'ffmpeg': {
        'api_version': 1,
        'max_arguments': 128,
        'max_argument_bytes': 8192,
        'max_total_argument_bytes': 32768,
        'options': ['-af', '-vf', '-map', '-ar', '-c:a'],
        'filters': ['loudnorm', 'atrim', 'asetpts', 'crop'],
      },
  },
});
PluginExecutionCapabilities capabilities() =>
    PluginExecutionCapabilities.fromBackendResponse(backendCapabilities());
Map<String, dynamic> analysisRequest([
  String analyzer = 'loudness',
  String id = 'a',
]) => copy({
  'id': id,
  'method': 'media.analyze',
  'analyzer': analyzer,
  'stream': {'type': analyzer == 'crop' ? 'video' : 'audio', 'index': 0},
  'options': switch (analyzer) {
    'silence' => {'threshold_db': -45, 'min_silence_seconds': 0.25},
    'crop' => {'black_threshold': 24 / 255, 'sample_count': 6},
    _ => {
      'target_i': -16,
      'target_tp': -1.5,
      'target_lra': 7,
      'dual_mono': false,
    },
  },
});
Map<String, dynamic> analysisResult([String analyzer = 'loudness']) => copy({
  'api_version': 1,
  'analyzer': analyzer,
  'stream': {'type': analyzer == 'crop' ? 'video' : 'audio', 'index': 0},
  'status': 'ok',
  'reason': null,
  'data': switch (analyzer) {
    'silence' => {
      'duration_seconds': 7,
      'leading_silence_seconds': 1,
      'trailing_silence_seconds': 1,
      'trim_start_seconds': 1,
      'trim_end_seconds': 6,
    },
    'crop' => {
      'duration_seconds': 4,
      'width': 320,
      'height': 240,
      'x': 32,
      'y': 40,
      'w': 256,
      'h': 160,
      'samples_requested': 6,
      'samples_valid': 6,
    },
    _ => {
      'duration_seconds': 8,
      'input_i': -23.45,
      'input_tp': -6.12,
      'input_lra': 4.2,
      'input_thresh': -33.6,
      'target_offset': 0.03,
    },
  },
});
Map<String, dynamic> nativeReply([String analyzer = 'loudness']) => {
  'id': 'parent-task',
  'success': true,
  'data': analysisResult(analyzer),
};
Map<String, dynamic> manifest({
  bool declared = true,
  String mediaType = 'audio',
  String version = '1.0.0',
}) => {
  'format_version': 1,
  'api_version': 1,
  'app_version': '>=6.0.0-beta3 <7.0.0',
  'id': 'org.example.analysis',
  'Basic_info': {
    'Name': 'Analysis',
    'Version': version,
    'IsPreview': false,
    'Summary': 'Test',
  },
  'module': 'plugin.wasm',
  if (declared) 'required_capabilities': ['media_analysis.v1'],
  'Node_info': [
    {
      'id': 'analyze',
      'name': 'Analyze',
      'fun': 'Test',
      'IsLogic': true,
      'IO': {'inputs': 1, 'outputs': 1},
      'input_types': [mediaType],
      'output_type': mediaType,
      'schema_version': 1,
      'fields': [],
    },
  ],
};
Uint8List package(Map<String, dynamic> value) {
  final bytes = utf8.encode(jsonEncode(value));
  return Uint8List.fromList(
    ZipEncoder().encode(
      Archive()
        ..addFile(ArchiveFile('manifest.json', bytes.length, bytes))
        ..addFile(ArchiveFile('plugin.wasm', 8, [0, 97, 115, 109, 1, 0, 0, 0])),
    ),
  );
}

Future<PluginManager> managerFor(
  Future<Map<String, dynamic>> Function(Map<String, dynamic>) execute, {
  bool declared = true,
  bool backend = true,
  String mediaType = 'audio',
}) async {
  final root = await Directory.systemTemp.createTemp('fpp-analysis-unit-');
  addTearDown(() => root.delete(recursive: true));
  final value = manifest(declared: declared, mediaType: mediaType);
  final normalized = PluginManifest.fromJson(value);
  final manager = PluginManager(
    root: root,
    appVersion: '6.0.0-beta3',
    catalog: PluginNodeCatalog(),
    runtime: CallbackPluginRuntime(
      (_, entry, request, _) async => switch (entry) {
        'Basic_info' => normalized.basicInfo.toJson(),
        'Node_info' => {
          'nodes': normalized.nodes.map((n) => n.toJson()).toList(),
        },
        'Node_editor_add' => {'fields': <Object>[]},
        _ => await execute(request),
      },
    ),
  );
  addTearDown(() {
    if (manager.featureEnabled) manager.dispose();
  });
  if (backend) manager.setExecutionCapabilities(capabilities());
  await manager.initialize();
  await manager.setFeatureEnabled(true);
  await manager.installPackage(package(value));
  await manager.setEnabled(normalized.id, true);
  return manager;
}

Map<String, dynamic> nodeRequest() => {
  'node_id': 'analyze',
  'params': <String, dynamic>{},
  'media_type': 'audio',
  'host': {
    'media_analysis': analysisCapability(),
    'capabilities': ['media_analysis.v1'],
    'ffmpeg': {'forged': true},
  },
};
PluginAnalysisContext context(
  PluginAnalyze analyze, {
  void Function()? active,
  void Function()? cancel,
  Future<void> Function(void Function())? wait,
  String type = 'audio',
}) => PluginAnalysisContext(
  taskId: 'parent-task',
  inputType: type,
  analyze: analyze,
  checkActive: active ?? () {},
  cancel: cancel ?? () {},
  waitUntilResumed: wait,
);

class _PluginBridge implements NativeBridge {
  final requests = <Map<String, dynamic>>[];
  final replies = <String>[];
  Map<String, dynamic>? Function(Map<String, dynamic>)? respond;

  @override
  int init() => 0;
  @override
  int request(String json) {
    final message = jsonDecode(json) as Map<String, dynamic>;
    requests.add(message);
    final reply = respond?.call(message);
    if (reply != null) replies.add(jsonEncode({'id': message['id'], ...reply}));
    return 0;
  }

  @override
  String? poll() => replies.isEmpty ? null : replies.removeAt(0);
  @override
  void shutdown() {}
}

class FakeProcess extends NativeProcessManager {
  bool available = true;
  final calls = <(String, String, Map<String, dynamic>)>[];
  Future<Map<String, dynamic>> Function(String, String, Map<String, dynamic>)?
  handle;
  @override
  bool get isRunning => available;
  @override
  Future<Map<String, dynamic>> requestWithId(
    String id,
    String action, [
    Map<String, dynamic>? params,
  ]) async {
    final p = copy(params!);
    calls.add((id, action, p));
    if (handle != null) return handle!(id, action, p);
    if (action == 'probe') {
      return {
        'id': id,
        'success': true,
        'data': {'media_type': 'audio', 'duration': 8},
      };
    }
    if (action == 'plugin_analyze') {
      return nativeReply(p['analysis']['analyzer'] as String)..['id'] = id;
    }
    await File(p['output'] as String).writeAsString('new-media');
    return {
      'id': id,
      'success': true,
      'data': {'output_path': p['output']},
    };
  }
}

Future<Map<String, dynamic>> hostExecute(
  Map<String, dynamic> request, {
  Object? continuation = const {'stage': 'after'},
  PluginInvocationBudget? budget,
  PluginAnalysisContext? binding,
  PluginAnalysisCapabilities? caps,
}) => const PluginAnalysisHost().execute(
  request: request,
  continuation: continuation,
  budget: budget ?? PluginInvocationBudget(5000),
  checkActive: () {},
  capabilities: caps ?? capabilities().analysis,
  context:
      binding ??
      context((_, _) async => nativeReply(request['analyzer'] as String)),
);

Map<String, dynamic> appCall(
  String input,
  String output, {
  String type = 'audio',
}) => {
  'input': input,
  'output': output,
  'media_type': type,
  'plugin': {
    'id': 'org.example.analysis',
    'node': 'analyze',
    'version': '1.0.0',
    'schema_version': 1,
  },
  'values': <String, dynamic>{},
};
/// A controlled child whose exit and both pipes remain owned after kill.
class OwnedProcess implements Process {
  final exited = Completer<int>();
  final output = StreamController<List<int>>();
  final errors = StreamController<List<int>>();
  final signals = <ProcessSignal>[];

  @override
  Future<int> get exitCode => exited.future;
  @override
  int get pid => 123;
  @override
  Stream<List<int>> get stdout => output.stream;
  @override
  Stream<List<int>> get stderr => errors.stream;
  @override
  IOSink get stdin => throw UnimplementedError();
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    return true;
  }
}

/// Observes listener ownership and can suppress UI notifications; never wakes waits.
class PauseTrackingState extends AppState {
  PauseTrackingState({required super.manager, required super.backend})
      : super.forPluginTest(capabilities: capabilities());

  final listeners = <VoidCallback>{};
  bool suppressNotifications = false;
  VoidCallback? onNextListener;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    listeners.add(listener);
    final next = onNextListener;
    onNextListener = null;
    next?.call();
  }

  @override
  void removeListener(VoidCallback listener) {
    listeners.remove(listener);
    super.removeListener(listener);
  }

  @override
  void notifyListeners() {
    if (!suppressNotifications) super.notifyListeners();
  }
}

Future<(AppState, FakeProcess, Directory)> appHarness(
  Future<Map<String, dynamic>> Function(Map<String, dynamic>) execute, {
  bool declared = true,
  String mediaType = 'audio',
  bool trackPause = false,
}) async {
  final manager = await managerFor(
    execute,
    declared: declared,
    mediaType: mediaType,
  );
  final process = FakeProcess();
  addTearDown(process.dispose);
  final state = trackPause
      ? PauseTrackingState(manager: manager, backend: BackendClient(process))
      : AppState.forPluginTest(
          manager: manager,
          backend: BackendClient(process),
          capabilities: capabilities(),
        );
  addTearDown(state.dispose);
  state.config
    ..pluginsEnabled = true
    ..fluidCloudProgress = false
    ..islandProgress = false;
  final root = await Directory.systemTemp.createTemp('fpp-publication-');
  addTearDown(() => root.delete(recursive: true));
  return (state, process, root);
}

Future<void> waitForCondition(bool Function() ready, String reason) async {
  final clock = Stopwatch()..start();
  while (!ready()) {
    if (clock.elapsed >= const Duration(seconds: 2)) {
      fail(reason);
    }
    // Yield to scheduled work; the deadline only turns a missing event into a failure.
    await Future<void>(() {});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('analysis capabilities require a complete real declaration, independently of FFmpeg', () {
    expect(
      PluginExecutionCapabilities.fromBackendResponse(
        backendCapabilities(ffmpeg: false),
      ).analysis,
      isNotNull,
    );
    expect(
      PluginExecutionCapabilities.fromBackendResponse({
        'success': true,
        'data': {'available': true},
      }).analysis,
      isNull,
    );
    final invalid = <Object?>[
      null,
      1,
      {},
      {...analysisCapability(), 'api_version': true},
      {...analysisCapability(), 'api_version': 1.5},
      {...analysisCapability(), 'extra': 1},
      {
        ...analysisCapability(),
        'analyzers': ['crop', 'crop'],
      },
      {
        ...analysisCapability(),
        'analyzers': ['unknown'],
      },
      {
        ...analysisCapability(),
        'limits': {...PluginAnalysisCapabilities.maxima, 'max_requests': 4},
      },
      {
        ...analysisCapability(),
        'limits': {...PluginAnalysisCapabilities.maxima, 'max_crop_samples': 2},
      },
      {
        ...analysisCapability(),
        'limits': {
          ...PluginAnalysisCapabilities.maxima,
          'max_total_wall_time_ms': 1,
        },
      },
      {
        ...analysisCapability(),
        'limits': {
          ...PluginAnalysisCapabilities.maxima,
          'max_request_bytes': true,
        },
      },
    ];
    for (final value in invalid) {
      final reply = backendCapabilities();
      (reply['data'] as Map)['media_analysis'] = value;
      final parsed = PluginExecutionCapabilities.fromBackendResponse(reply);
      expect(parsed.analysis, isNull, reason: '$value');
      expect(parsed.supportsFfmpeg, isTrue);
    }
    for (final key in PluginAnalysisCapabilities.maxima.keys) {
      final value = analysisCapability();
      (value['limits'] as Map).remove(key);
      expect(
        PluginAnalysisCapabilities.fromBackend(value),
        isNull,
        reason: key,
      );
    }
    final forged = capabilities().toRequestHost();
    expect(forged['capabilities'], isNot(contains('media_analysis.v1')));
    expect(forged, isNot(contains('media_analysis')));
  });
  for (final analyzer in ['loudness', 'silence', 'crop']) {
    test(
      '$analyzer request and normalized response traverse the closed host',
      () async {
        final reply = await hostExecute(
          analysisRequest(analyzer),
          binding: context((request, timeout) async {
            expect(request, analysisRequest(analyzer));
            expect(timeout.inMilliseconds, 120000);
            return nativeReply(analyzer);
          }, type: analyzer == 'crop' ? 'video' : 'audio'),
        );
        expect(reply, {
          'id': 'a',
          'ok': true,
          'result': analysisResult(analyzer),
        });
      },
    );
  }
  test('request scalar boundaries and injected path/argv/action are rejected before dispatch', () async {
    var calls = 0;
    final bad = <Map<String, dynamic>>[];
    for (final key in [
      'path',
      'input',
      'output',
      'url',
      'command',
      'arguments',
      'filter',
      'action',
      'timeout',
      'limits',
    ]) {
      bad.add({...analysisRequest(), key: '/private/media'});
      final value = analysisRequest();
      (value['options'] as Map)[key] = 'hidden';
      bad.add(value);
    }
    for (final index in [-1, 16, 1.5, true, '0', null]) {
      final value = analysisRequest();
      (value['stream'] as Map)['index'] = index;
      bad.add(value);
    }
    for (final value in [
      true,
      '-16',
      null,
      -70.0001,
      -4.9999,
      double.infinity,
    ]) {
      final request = analysisRequest();
      (request['options'] as Map)['target_i'] = value;
      bad.add(request);
    }
    for (final analyzer in ['silence', 'crop']) {
      final value = analysisRequest(analyzer);
      (value['stream'] as Map)['type'] = analyzer == 'crop' ? 'audio' : 'video';
      bad.add(value);
    }
    for (final request in bad) {
      final response = await hostExecute(
        request,
        binding: context((_, _) async {
          calls++;
          return nativeReply();
        }),
      );
      expect(response, {
        'id': 'a',
        'ok': false,
        'error': 'invalid_host_request',
      });
    }
    expect(calls, 0);
    for (final id in ['', '../a', '中文', 'a b', 'a\u0000', 'a\n', 'a\r', 'a\r\n', 'a' * 129]) {
      await expectLater(
        hostExecute({...analysisRequest(), 'id': id}),
        throwsA(errorCode('invalid_host_request')),
      );
    }
  });
  test(
    'failed analysis IDs cannot be reused and counts include invalid requests',
    () async {
      final budget = PluginInvocationBudget(5000);
      final invalid = {...analysisRequest(), 'input': 'forged'};
      expect((await hostExecute(invalid, budget: budget))['ok'], isFalse);
      await expectLater(
        hostExecute(analysisRequest(), budget: budget),
        throwsA(errorCode('host_budget')),
      );
      final attempts = PluginInvocationBudget(5000);
      for (var i = 0; i < 3; i++) {
        await hostExecute({...invalid, 'id': 'a$i'}, budget: attempts);
      }
      await expectLater(
        hostExecute({...invalid, 'id': 'fourth'}, budget: attempts),
        throwsA(errorCode('host_budget')),
      );
    },
  );
  test(
    'request/state/depth limits terminate without backend dispatch',
    () async {
      for (final request in [
        {...analysisRequest(), 'payload': 'x' * 4096},
      ]) {
        await expectLater(
          hostExecute(request),
          throwsA(errorCode('host_budget')),
        );
      }
      await expectLater(
        hostExecute(analysisRequest(), continuation: 'x' * 8191),
        throwsA(errorCode('host_budget')),
      );
      Object? deep = 1;
      for (var i = 0; i < 17; i++) {
        deep = [deep];
      }
      await expectLater(
        hostExecute(analysisRequest(), continuation: deep),
        throwsA(errorCode('host_budget')),
      );
    },
  );
  test(
    'safe errors retain three keys; malformed and late replies are terminal',
    () async {
      final request = analysisRequest();
      for (final mark in [
        'analysis_stream_missing',
        'analysis_unsupported_input',
        'analysis_failed',
      ]) {
        expect(
          await hostExecute(
            request,
            binding: context(
              (_, _) async => {
                'id': 'parent-task',
                'success': false,
                'error': mark,
                'error_code': mark,
                'error_stage': 'media.analysis',
              },
            ),
          ),
          {'id': 'a', 'ok': false, 'error': mark},
        );
      }
      final invalid = <Map<String, dynamic>>[
        nativeReply()..['id'] = 'guest-id',
        nativeReply()..['success'] = 'true',
        nativeReply()..['raw_log'] = '/host/path',
        nativeReply()..['data']['data']['input_i'] = '-16',
        nativeReply()..['data']['data']['input_i'] = null,
        nativeReply()..['data']['stream']['index'] = 1,
        nativeReply()..['data']['data']['extra'] = 4,
        {
          'id': 'parent-task',
          'success': false,
          'error': '/host/private',
          'error_code': 'analysis_failed',
          'error_stage': 'media.analysis',
        },
      ];
      for (final reply in invalid) {
        await expectLater(
          hostExecute(request, binding: context((_, _) async => reply)),
          throwsA(errorCode('invalid_response')),
        );
      }
      await expectLater(
        hostExecute(
          request,
          binding: context(
            (_, _) async => nativeReply()..['data']['extra'] = 'x' * 16384,
          ),
        ),
        throwsA(errorCode('host_budget')),
      );
      for (final code in ['analysis_timeout', 'host_budget', 'cancelled']) {
        await expectLater(
          hostExecute(
            request,
            binding: context(
              (_, _) async => {
                'id': 'parent-task',
                'success': false,
                'error': code,
                'error_code': code,
                'error_stage': 'media.analysis',
              },
            ),
          ),
          throwsA(errorCode(code)),
        );
      }
    },
  );
  test(
    'no-result/all-silent are validated successes, unsafe geometry is rejected',
    () async {
      for (final analyzer in ['loudness', 'crop']) {
        final result = analysisResult(analyzer)
          ..['status'] = 'no_result'
          ..['data'] = null
          ..['reason'] = analyzer == 'crop'
              ? 'insufficient_samples'
              : 'non_finite_measurement';
        final response = await hostExecute(
          analysisRequest(analyzer),
          binding: context(
            (_, _) async => {
              'id': 'parent-task',
              'success': true,
              'data': result,
            },
            type: analyzer == 'crop' ? 'video' : 'audio',
          ),
        );
        expect(response['ok'], isTrue);
      }
      final silent = analysisResult('silence')..['status'] = 'all_silent';
      silent['data'] = {
        'duration_seconds': 4,
        'leading_silence_seconds': 4,
        'trailing_silence_seconds': 4,
        'trim_start_seconds': null,
        'trim_end_seconds': null,
      };
      expect(
        (await hostExecute(
          analysisRequest('silence'),
          binding: context(
            (_, _) async => {
              'id': 'parent-task',
              'success': true,
              'data': silent,
            },
          ),
        ))['ok'],
        isTrue,
      );
      for (final patch in [
        {'x': 33},
        {'w': 320},
        {'w': 2, 'h': 2},
        {'samples_valid': 2},
        {'samples_requested': 7},
      ]) {
        final result = analysisResult('crop');
        (result['data'] as Map).addAll(patch);
        await expectLater(
          hostExecute(
            analysisRequest('crop'),
            binding: context(
              (_, _) async => {
                'id': 'parent-task',
                'success': true,
                'data': result,
              },
              type: 'video',
            ),
          ),
          throwsA(errorCode('invalid_response')),
        );
      }
    },
  );
  test('manager freezes params/locale, overwrites caller capabilities, and resumes same entry', () async {
    final seen = <Map<String, dynamic>>[];
    final manager = await managerFor((request) async {
      seen.add(copy(request));
      return request.containsKey('host_response')
          ? {'operation': 'media.copy'}
          : {
              'host_request': analysisRequest(),
              'continuation': {'stage': 'after'},
            };
    });
    final original = nodeRequest();
    final result = await manager.invoke(
      'org.example.analysis',
      'Node_execute',
      original,
      analysisContext: context((_, _) async {
        (original['params'] as Map)['forged'] = 1;
        return nativeReply();
      }),
    );
    expect(result, {'operation': 'media.copy'});
    expect(seen.length, 2);
    expect(seen[0]['host']['capabilities'], contains('media_analysis.v1'));
    expect(seen[0]['host']['media_analysis'], analysisCapability());
    expect(seen[1]['params'], isEmpty);
    expect(seen[1]['continuation'], {'stage': 'after'});
    expect(seen[1]['host_response'], {
      'id': 'a',
      'ok': true,
      'result': analysisResult(),
    });
    expect(jsonEncode(seen), isNot(contains(manager.root.path)));
    await expectLater(
      manager.invoke('org.example.analysis', 'Node_execute', nodeRequest()),
      throwsA(errorCode('capability_unavailable')),
    );
  });
  test(
    'offline install recognizes analysis but enabling requires backend support',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'fpp-offline-analysis-',
      );
      addTearDown(() => root.delete(recursive: true));
      final manager = PluginManager(
        root: root,
        runtime: const UnavailablePluginRuntime(),
        appVersion: '6.0.0-beta3',
        catalog: PluginNodeCatalog(),
      );
      addTearDown(manager.dispose);
      await manager.initialize();
      await manager.setFeatureEnabled(true);
      await manager.installPackage(package(manifest()));
      expect(manager.plugins.single.enabled, isFalse);
      await expectLater(
        manager.setEnabled('org.example.analysis', true),
        throwsA(errorCode('capability_unavailable')),
      );
    },
  );
  test('undeclared old plugin cannot gain analysis through forged host JSON or internal binding', () async {
    var dispatch = 0;
    final seen = <Map<String, dynamic>>[];
    final manager = await managerFor((request) async {
      seen.add(copy(request));
      return request.containsKey('host_response')
          ? {'operation': 'media.copy'}
          : {'host_request': analysisRequest(), 'continuation': null};
    }, declared: false);
    await manager.invoke(
      'org.example.analysis',
      'Node_execute',
      nodeRequest(),
      analysisContext: context((_, _) async {
        dispatch++;
        return nativeReply();
      }),
    );
    expect(dispatch, 0);
    expect(seen[0]['host'], isNot(contains('media_analysis')));
    expect(
      seen[0]['host']['capabilities'],
      isNot(contains('media_analysis.v1')),
    );
    expect(seen[1]['host_response'], {
      'id': 'a',
      'ok': false,
      'error': 'analysis_unavailable',
    });
    final editor = await manager.invoke(
      'org.example.analysis',
      'Node_editor_add',
      nodeRequest(),
      analysisContext: context((_, _) async => nativeReply()),
    );
    expect(editor, {'fields': []});
  });
  for (final event in [
    'disable',
    'node',
    'uninstall',
    'upgrade',
    'rollback',
    'settings',
    'feature',
    'tools',
    'dispose',
    'cancel',
  ]) {
    test(
      '$event revokes a pending analysis before late success can resume guest',
      () async {
        var executeCalls = 0;
        var cancelCalls = 0;
        var cancelled = false;
        final entered = Completer<void>();
        final reply = Completer<Map<String, dynamic>>();
        final manager = await managerFor((_) async {
          executeCalls++;
          return {'host_request': analysisRequest(), 'continuation': null};
        });
        final future = manager.invoke(
          'org.example.analysis',
          'Node_execute',
          nodeRequest(),
          isCancelled: () => cancelled,
          analysisContext: context(
            (_, _) {
              entered.complete();
              return reply.future;
            },
            cancel: () {
              cancelCalls++;
            },
          ),
        );
        final expectation = expectLater(
          future,
          throwsA(isA<PluginException>()),
        );
        await entered.future;
        Future<void>? mutation;
        switch (event) {
          case 'disable':
            mutation = manager.setEnabled('org.example.analysis', false);
          case 'node':
            mutation = manager.setNodeEnabled(
              'org.example.analysis',
              'analyze',
              false,
            );
          case 'uninstall':
            mutation = manager.uninstall('org.example.analysis');
          case 'upgrade':
            await manager.installPackage(package(manifest(version: '1.1.0')));
          case 'rollback':
            await expectLater(
              manager.rollback('org.example.analysis'),
              throwsA(isA<PluginException>()),
            );
          case 'settings':
            await manager.updateSettings('org.example.analysis', {});
          case 'feature':
            mutation = manager.setFeatureEnabled(false);
          case 'tools':
            manager.setExecutionCapabilities(
              const PluginExecutionCapabilities(),
            );
          case 'dispose':
            manager.dispose();
          case 'cancel':
            cancelled = true;
        }
        reply.complete(nativeReply());
        await expectation;
        if (mutation != null) await mutation;
        expect(executeCalls, 1);
        expect(cancelCalls, greaterThan(0));
      },
    );
  }
  test(
    'paused bounded result waits for resume without dispatching another guest',
    () async {
      var guest = 0;
      final paused = Completer<void>();
      var waits = 0;
      final manager = await managerFor((request) async {
        guest++;
        return request.containsKey('host_response')
            ? {'operation': 'media.copy'}
            : {'host_request': analysisRequest(), 'continuation': null};
      });
      final stored = Completer<void>();
      final future = manager.invoke(
        'org.example.analysis',
        'Node_execute',
        nodeRequest(),
        analysisContext: context(
          (_, _) async => nativeReply(),
          wait: (check) async {
            waits++;
            if (waits == 3) {
              stored.complete();
              await paused.future;
              check();
            }
          },
        ),
      );
      await stored.future;
      expect(guest, 1);
      paused.complete();
      await future;
      expect(guest, 2);
    },
  );
  test('every analyzer option accepts exact endpoints and rejects wrong scalar types', () async {
    final ranges = <String, Map<String, (num, num)>>{
      'loudness': {
        'target_i': (-70, -5),
        'target_tp': (-9, 0),
        'target_lra': (1, 50),
      },
      'silence': {'threshold_db': (-80, -20), 'min_silence_seconds': (0.05, 2)},
      'crop': {'black_threshold': (0, 0.25), 'sample_count': (3, 12)},
    };
    for (final analyzer in ranges.entries) {
      for (final field in analyzer.value.entries) {
        for (final value in [field.value.$1, field.value.$2]) {
          final request = analysisRequest(analyzer.key);
          request['options'][field.key] = value;
          expect(
            () => PluginAnalysisHost.validateRequest(request),
            returnsNormally,
          );
        }
        for (final value in [
          field.value.$1 - 0.001,
          field.value.$2 + 0.001,
          true,
          '0',
          null,
        ]) {
          final request = analysisRequest(analyzer.key);
          request['options'][field.key] = value;
          expect(
            () => PluginAnalysisHost.validateRequest(request),
            throwsA(errorCode('invalid_host_request')),
          );
        }
      }
    }
    for (final index in [0, 15]) {
      final request = analysisRequest();
      request['stream']['index'] = index;
      expect(
        () => PluginAnalysisHost.validateRequest(request),
        returnsNormally,
      );
    }
  });
  test('exact request/state byte limits are inclusive', () async {
    final request = {...analysisRequest(), 'padding': ''};
    final overhead = utf8.encode(jsonEncode(request)).length;
    request['padding'] = 'x' * (4096 - overhead);
    expect((await hostExecute(request))['error'], 'invalid_host_request');
    request['padding'] = 'x' * (4097 - overhead);
    await expectLater(hostExecute(request), throwsA(errorCode('host_budget')));
    expect(
      (await hostExecute(analysisRequest(), continuation: 'x' * 8190))['ok'],
      isTrue,
    );
    await expectLater(
      hostExecute(analysisRequest(), continuation: 'x' * 8191),
      throwsA(errorCode('host_budget')),
    );
  });
  for (final stage in ['analysis', 'output']) {
    test(
      'pause racing with $stage reply holds guest and public output until real resume',
      () async {
        var guests = 0;
        final entered = Completer<void>();
        final reply = Completer<Map<String, dynamic>>();
        final signalEntered = Completer<void>();
        final signalResult = Completer<bool>();
        final h = await appHarness((request) async {
          guests++;
          return request.containsKey('host_response')
              ? {
                  'operation': 'ffmpeg.execute',
                  'arguments': ['-af', 'anull'],
                }
              : {'host_request': analysisRequest(), 'continuation': null};
        });
        final input = File('${h.$3.path}/input.wav')
          ..writeAsStringSync('input-media');
        final output = File('${h.$3.path}/public.wav')
          ..writeAsStringSync('old-public');
        h.$1.addTaskForTest(
          TaskInfo(
            id: 'parent-task',
            videoId: 'v',
            filename: 'input.wav',
            inputPath: input.path,
            outputPath: output.path,
            status: TaskStatus.processing,
            config: TranscodeConfig(),
          ),
        );
        h.$1.pauseSignalForTest = (id, pause) {
          expect(pause, isTrue);
          signalEntered.complete();
          return signalResult.future;
        };
        h.$2.handle = (id, action, params) async {
          if (action == 'probe') {
            return {
              'id': id,
              'success': true,
              'data': {'media_type': 'audio', 'duration': 8},
            };
          }
          if (action == 'plugin_analyze') {
            if (stage == 'analysis') {
              entered.complete();
              return reply.future;
            }
            return nativeReply();
          }
          await File(params['output'] as String).writeAsString('new-media');
          if (stage == 'analysis') return {'id': id, 'success': true};
          entered.complete();
          return reply.future;
        };
        final future = h.$1.runPluginCallForTest(
          TaskProcessRunner().createRun(),
          'parent-task',
          appCall(input.path, output.path),
        );
        await entered.future;
        final pause = h.$1.pauseTask('parent-task');
        await signalEntered.future;
        reply.complete(
          stage == 'analysis'
              ? nativeReply()
              : {'id': 'parent-task', 'success': true},
        );
        // Drain scheduled replies to the explicit pause gate; no wall-clock sleep.
        await Future<void>(() {});
        expect(guests, stage == 'analysis' ? 1 : 2);
        expect(output.readAsStringSync(), 'old-public');
        signalResult.complete(true);
        expect(await pause, isTrue);
        expect(output.readAsStringSync(), 'old-public');
        h.$1.pauseSignalForTest =
            null; // Worker has replied; resume releases its retained result.
        expect(await h.$1.resumeTask('parent-task'), isTrue);
        expect((await future)['success'], isTrue);
        expect(output.readAsStringSync(), 'new-media');
      },
    );
  }
  for (final scheduled in [false, true]) {
    for (final stage in ['analysis', 'guest', 'output']) {
      for (final event in [
        'dispose',
        'cancel',
        'disable',
        'upgrade',
        'feature',
        'tools',
        'input',
      ]) {
        test(
          'F1 $event releases paused $stage through ${scheduled ? 'processNextTask' : 'direct invocation'}',
          () async {
            var guests = 0;
            final entered = Completer<void>();
            final reply = Completer<Map<String, dynamic>>();
            final h = await appHarness((request) async {
              guests++;
              if (!request.containsKey('host_response')) {
                return {
                  'host_request': analysisRequest(),
                  'continuation': null,
                };
              }
              if (stage == 'guest') {
                entered.complete();
                return reply.future;
              }
              return {
                'operation': 'ffmpeg.execute',
                'arguments': ['-af', 'anull'],
              };
            }, trackPause: true);
            final state = h.$1 as PauseTrackingState;
            final manager = state.plugins!;
            final input = File('${h.$3.path}/input.wav')
              ..writeAsStringSync('input-media');
            final output = File('${h.$3.path}/public.wav')
              ..writeAsStringSync('old-public');
            final call = appCall(input.path, output.path);
            state.addTaskForTest(
              TaskInfo(
                id: 'parent-task',
                videoId: 'v',
                filename: 'input.wav',
                inputPath: input.path,
                outputPath: output.path,
                status: scheduled ? TaskStatus.pending : TaskStatus.processing,
                config: TranscodeConfig(),
                pipelineCalls: scheduled
                    ? [
                        BackendCall(
                          action: '_plugin',
                          params: call,
                          producerId: 'plugin',
                          terminalOutput: true,
                        ),
                      ]
                    : null,
              ),
            );
            final signalEntered = Completer<void>();
            final signalResult = Completer<bool>();
            state.pauseSignalForTest = (_, pause) {
              expect(pause, isTrue);
              signalEntered.complete();
              return signalResult.future;
            };
            h.$2.handle = (id, action, params) async {
              if (action == 'probe') {
                return {
                  'id': id,
                  'success': true,
                  'data': {'media_type': 'audio', 'duration': 8},
                };
              }
              if (action == 'plugin_analyze') {
                if (stage == 'analysis') {
                  entered.complete();
                  return reply.future;
                }
                return nativeReply();
              }
              expect(action, 'plugin_ffmpeg');
              expect(
                stage,
                'output',
                reason: 'No output dispatch after a paused analysis/guest',
              );
              await File(params['output'] as String).writeAsString('new-media');
              entered.complete();
              return reply.future;
            };
            final run = TaskProcessRunner().createRun();
            Future<Object>? outcome;
            if (scheduled) {
              await state.processNextTask();
            } else {
              outcome = state
                  .runPluginCallForTest(run, 'parent-task', call)
                  .then<Object>(
                    (result) => result,
                    onError: (Object error, StackTrace stack) => error,
                  );
            }
            await entered.future;
            final pausing = state.pauseTask('parent-task');
            await signalEntered.future;
            reply.complete(switch (stage) {
              'analysis' => nativeReply(),
              'guest' => {
                'operation': 'ffmpeg.execute',
                'arguments': ['-af', 'anull'],
              },
              _ => {'id': 'parent-task', 'success': true},
            });
            // Deliver the complete reply while actual pause control is pending.
            await Future<void>(() {});
            signalResult.complete(true);
            expect(await pausing, isTrue);
            await Future<void>(() {});
            expect(guests, stage == 'analysis' ? 1 : 2);
            expect(state.listeners, isNotEmpty);
            expect(state.backend.isTaskRunning('parent-task'), isFalse);
            expect(
              h.$3.listSync().whereType<Directory>(),
              hasLength(stage == 'output' ? 1 : 0),
            );
            expect(output.readAsStringSync(), 'old-public');
            if (scheduled) {
              expect(state.isTaskRunActiveForTest('parent-task'), isTrue);
            }

            // Terminal cleanup must work independently of the UI notifier.
            state.suppressNotifications = true;
            switch (event) {
              case 'dispose':
                state.dispose();
              case 'cancel':
                if (scheduled) {
                  state.cancelTask('parent-task');
                } else {
                  run.cancel();
                }
              case 'disable':
                await manager.setEnabled('org.example.analysis', false);
              case 'upgrade':
                await manager.installPackage(
                  package(manifest(version: '1.1.0')),
                );
              case 'feature':
                await manager.setFeatureEnabled(false);
              case 'tools':
                manager.setExecutionCapabilities(
                  const PluginExecutionCapabilities(),
                );
              case 'input':
                input.writeAsStringSync('changed-input-with-different-size');
            }
            if (scheduled) {
              await waitForCondition(
                () => !state.isTaskRunActiveForTest('parent-task'),
                '$event must release the actual scheduled task run',
              );
              expect(
                state.tasks.single.status,
                event == 'cancel'
                    ? TaskStatus.cancelled
                    : event == 'dispose'
                    ? TaskStatus.paused
                    : TaskStatus.failed,
              );
            } else {
              final result = await outcome!.timeout(const Duration(seconds: 2));
              if (event == 'cancel' && result is TaskProcessCancelled) {
                expect(run.isCancelled, isTrue);
              } else {
                expect(result, isA<Map<String, dynamic>>());
                expect((result as Map<String, dynamic>)['success'], isFalse);
              }
            }
            expect(state.listeners, isEmpty);
            expect(h.$3.listSync().whereType<Directory>(), isEmpty);
            expect(output.readAsStringSync(), 'old-public');
            expect(guests, stage == 'analysis' ? 1 : 2);
          },
        );
      }
    }
  }
  for (final event in ['dispose', 'cancel']) {
    test('F1 $event during pause subscription has no lost signal', () async {
      final h = await appHarness(
        (_) async => {
          'operation': 'ffmpeg.execute',
          'arguments': ['-af', 'anull'],
        },
        declared: false,
        trackPause: true,
      );
      final state = h.$1 as PauseTrackingState;
      final input = File('${h.$3.path}/input.wav')..writeAsStringSync('input');
      final output = File('${h.$3.path}/public.wav')
        ..writeAsStringSync('old-public');
      state.addTaskForTest(
        TaskInfo(
          id: 'parent-task',
          videoId: 'v',
          filename: 'input.wav',
          inputPath: input.path,
          outputPath: output.path,
          status: TaskStatus.processing,
          config: TranscodeConfig(),
        ),
      );
      final entered = Completer<void>();
      final reply = Completer<Map<String, dynamic>>();
      final signalEntered = Completer<void>();
      final signalResult = Completer<bool>();
      state.pauseSignalForTest = (_, _) {
        signalEntered.complete();
        return signalResult.future;
      };
      h.$2.handle = (id, action, params) async {
        if (action == 'probe') {
          return {
            'id': id,
            'success': true,
            'data': {'media_type': 'audio', 'duration': 8},
          };
        }
        expect(action, 'plugin_ffmpeg');
        await File(params['output'] as String).writeAsString('new-media');
        entered.complete();
        return reply.future;
      };
      final run = TaskProcessRunner().createRun();
      final outcome = state
          .runPluginCallForTest(
            run,
            'parent-task',
            appCall(input.path, output.path),
          )
          .then<Object>(
            (result) => result,
            onError: (Object error, StackTrace stack) => error,
          );
      await entered.future;
      final pausing = state.pauseTask('parent-task');
      await signalEntered.future;
      final subscribed = Completer<void>();
      state.suppressNotifications = true;
      state.onNextListener = () {
        if (event == 'dispose') {
          state.dispose();
        } else {
          run.cancel();
        }
        subscribed.complete();
      };
      reply.complete({'id': 'parent-task', 'success': true});
      await subscribed.future;
      signalResult.complete(true);
      expect(await pausing, event != 'dispose');
      final result = await outcome.timeout(const Duration(seconds: 2));
      if (event == 'cancel') {
        expect(result, isA<TaskProcessCancelled>());
      } else {
        expect((result as Map<String, dynamic>)['success'], isFalse);
      }
      expect(state.listeners, isEmpty);
      expect(h.$3.listSync().whereType<Directory>(), isEmpty);
      expect(output.readAsStringSync(), 'old-public');
    });
  }
  test('F1 run cancellation wakes subscribers but retains process and pipe ownership', () async {
    final starting = Completer<Process>();
    final child = OwnedProcess();
    final run = TaskProcessRunner(
      starter: (_, _) => starting.future,
      windows: false,
    ).createRun();
    var cancelled = false;
    var idle = false;
    final cancellation = run.onCancelled.listen((_) => cancelled = true);
    final outcome = run
        .run('controlled-child', const [])
        .then<Object>(
          (result) => result,
          onError: (Object error, StackTrace stack) => error,
        );
    unawaited(run.idle.then((_) => idle = true));
    run.cancel();
    expect(cancelled, isTrue);
    expect(run.isActive, isTrue);
    expect(idle, isFalse);
    starting.complete(child);
    await Future<void>(() {});
    expect(
      child.signals,
      containsAllInOrder([ProcessSignal.sigcont, ProcessSignal.sigterm]),
    );
    expect(idle, isFalse);
    child.exited.complete(0);
    await Future<void>(() {});
    expect(run.isActive, isTrue);
    expect(
      idle,
      isFalse,
      reason: 'Process exit alone must not release retained pipes',
    );
    child.output.add(utf8.encode('trailing output'));
    await child.output.close();
    expect(run.isActive, isTrue);
    expect(idle, isFalse, reason: 'stderr is still owned');
    await child.errors.close();
    expect(await outcome, isA<TaskProcessCancelled>());
    await run.idle;
    expect(run.isActive, isFalse);
    expect(idle, isTrue);
    await cancellation.cancel();
  });
  test('backend unavailable means no capability broadcast, guest, analysis or output', () async {
    var guests = 0;
    final h = await appHarness((_) async {
      guests++;
      return {'operation': 'media.copy'};
    });
    h.$2.available = false;
    final input = File('${h.$3.path}/input.wav')..writeAsStringSync('input');
    final output = File('${h.$3.path}/public.wav')..writeAsStringSync('old');
    final result = await h.$1.runPluginCallForTest(
      TaskProcessRunner().createRun(),
      'parent-task',
      appCall(input.path, output.path),
    );
    expect(result['success'], isFalse);
    expect(result['error'], contains('capability_unavailable'));
    expect(h.$2.calls, isEmpty);
    expect(guests, 0);
    expect(output.readAsStringSync(), 'old');
  });
  for (final event in [
    'input during analysis',
    'input during output',
    'disable during output',
    'cancel during output',
    'failed output',
  ]) {
    test(
      '$event preserves existing public target and removes staging',
      () async {
        final h = await appHarness(
          (request) async => request.containsKey('host_response')
              ? {
                  'operation': 'ffmpeg.execute',
                  'arguments': ['-af', 'anull'],
                }
              : {'host_request': analysisRequest(), 'continuation': null},
        );
        final input = File('${h.$3.path}/input.wav')
          ..writeAsStringSync('input-media');
        final output = File('${h.$3.path}/public.wav')
          ..writeAsStringSync('old-public');
        final run = TaskProcessRunner().createRun();
        Future<void>? mutation;
        h.$2.handle = (id, action, params) async {
          if (action == 'probe') {
            return {
              'id': id,
              'success': true,
              'data': {'media_type': 'audio', 'duration': 8},
            };
          }
          if (action == 'plugin_analyze') {
            if (event == 'input during analysis') {
              input.writeAsStringSync('changed-input-different-size');
            }
            return nativeReply()..['id'] = id;
          }
          await File(params['output'] as String)
              .writeAsString('partial-or-complete');
          if (event == 'input during output') {
            input.writeAsStringSync('changed-input-different-size');
          }
          if (event == 'disable during output') {
            mutation = h.$1.plugins!.setEnabled('org.example.analysis', false);
          }
          if (event == 'cancel during output') run.cancel();
          return {'id': id, 'success': event != 'failed output'};
        };
        final future = h.$1.runPluginCallForTest(
          run,
          'parent-task',
          appCall(input.path, output.path),
        );
        if (event == 'cancel during output') {
          await expectLater(future, throwsA(isA<TaskProcessCancelled>()));
        } else {
          expect((await future)['success'], isFalse);
        }
        if (mutation != null) await mutation;
        expect(output.readAsStringSync(), 'old-public');
        expect(h.$3.listSync().whereType<Directory>(), isEmpty);
      },
    );
  }
  for (final operation in [
    'media.copy',
    'audio.volume',
    'video.flip',
    'video.scale',
    'ffmpeg.execute',
  ]) {
    test(
      'legacy $operation still applies through the real task publication path',
      () async {
        final type = operation.startsWith('video.') ? 'video' : 'audio';
        final h = await appHarness(
          (_) async => switch (operation) {
            'audio.volume' => {'operation': operation, 'decibels': -3},
            'video.flip' => {'operation': operation, 'axis': 'horizontal'},
            'video.scale' => {
              'operation': operation,
              'width': 320,
              'height': 240,
            },
            'ffmpeg.execute' => {
              'operation': operation,
              'arguments': ['-af', 'anull'],
            },
            _ => {'operation': operation},
          },
          declared: false,
          mediaType: type,
        );
        final input = File(
          '${h.$3.path}/input.${type == 'audio' ? 'wav' : 'mkv'}',
        )..writeAsStringSync('original-media');
        final output = File(
          '${h.$3.path}/public.${type == 'audio' ? 'wav' : 'mkv'}',
        );
        final result = await h.$1.runPluginCallForTest(
          TaskProcessRunner().createRun(),
          'parent-task',
          appCall(input.path, output.path, type: type),
        );
        expect(result['success'], isTrue);
        expect(
          output.readAsStringSync(),
          operation == 'media.copy' ? 'original-media' : 'new-media',
        );
        expect(h.$2.calls.where((c) => c.$2 == 'plugin_analyze'), isEmpty);
      },
    );
  }
  testWidgets('bounded Wasm rejects duplicate IDs and releases them on timeout', (
    tester,
  ) async {
    final bridge = _PluginBridge();
    final process = NativeProcessManager.withBridgeFactory((_) => bridge);
    await process.start('test');
    final backend = BackendClient(process);
    Future<Map<String, dynamic>> invoke(String entry, {String? taskId}) =>
        backend.invokePlugin(
          modulePath: 'plugin.wasm',
          entry: entry,
          request: const {},
          limits: const {},
          taskId: taskId,
          timeoutSeconds: 1,
        );
    try {
      // Use a generated-looking ID to exercise the shared request namespace.
      const owner = 'req_1';
      final replies = <Map<String, dynamic>>[];
      unawaited(invoke('Node_execute', taskId: owner).then(replies.add));
      final duplicate = invoke('Node_execute', taskId: owner);
      expect(bridge.requests.single['id'], owner);
      expect((await duplicate)['success'], isFalse);
      expect(backend.isTaskRunning(owner), isFalse);

      bridge.respond = (_) => {'success': true};
      final metadata = invoke('Basic_info', taskId: owner);
      final unbound = invoke('Node_execute');
      await tester.pump(const Duration(seconds: 1));
      expect(await metadata, {'id': 'req_2', 'success': true});
      expect(await unbound, {'id': 'req_3', 'success': true});
      expect(replies.single['id'], owner);
      expect(replies.single['success'], isFalse);
      expect(replies.single['error'], contains('超时'));

      final retry = invoke('Node_execute', taskId: owner);
      await tester.pump(const Duration(seconds: 1));
      expect(await retry, {'id': owner, 'success': true});
    } finally {
      backend.dispose();
      process.dispose();
    }
  });

  test('AppState cancellation targets every Node_execute transport ID', () async {
    const owner = 'parent-task';
    final root = await Directory.systemTemp.createTemp('fpp-plugin-cancel-');
    addTearDown(() => root.delete(recursive: true));
    final bridge = _PluginBridge();
    final process = NativeProcessManager.withBridgeFactory((_) => bridge);
    addTearDown(process.dispose);
    await process.start('test');
    final backend = BackendClient(process);
    final value = manifest();
    final plugin = PluginManifest.fromJson(value);
    final executions = <Map<String, dynamic>>[];
    final resumed = Completer<void>();
    bridge.respond = (message) {
      if (message['action'] == 'probe') {
        return {'success': true, 'data': {'media_type': 'audio', 'duration': 8}};
      }
      if (message['action'] == 'plugin_analyze') return nativeReply();
      if (message['action'] != 'plugin_invoke') return null;
      final params = message['params'] as Map;
      if (params['entry'] == 'Node_execute') {
        executions.add(message);
        if (params['request'].containsKey('host_response')) {
          resumed.complete();
          return null; // Cancel while resumed Wasm runs.
        }
      }
      return {
        'success': true,
        'execution': {'guest_us': 1},
        'data': switch (params['entry']) {
          'Basic_info' => plugin.basicInfo.toJson(),
          'Node_info' => {'nodes': [plugin.nodes.single.toJson()]},
          'Node_editor_add' => {'fields': <Object>[]},
          _ => {'host_request': analysisRequest(), 'continuation': null},
        },
      };
    };
    final manager = PluginManager(
      root: root,
      appVersion: '6.0.0-beta3',
      catalog: PluginNodeCatalog(),
      runtime: NativePluginRuntime((path, entry, request, limits, {taskId}) {
        if (entry != 'Node_execute') expect(taskId, isNull);
        return backend.invokePlugin(
          modulePath: path,
          entry: entry,
          request: request,
          limits: limits.toJson(),
          taskId: taskId,
        );
      }),
    );
    final state = AppState.forPluginTest(
      manager: manager,
      backend: backend,
      capabilities: capabilities(),
    );
    addTearDown(state.dispose);
    state.config
      ..pluginsEnabled = true
      ..fluidCloudProgress = false
      ..islandProgress = false;
    await manager.initialize();
    await manager.setFeatureEnabled(true);
    await manager.installPackage(package(value));
    await manager.setEnabled(plugin.id, true);
    await manager.invoke(plugin.id, 'Node_editor_add', {
      'node_id': 'analyze',
    }, taskId: owner);
    expect(bridge.requests.map((r) => r['id']), everyElement(startsWith('req_')));

    final input = File('${root.path}/input.wav')..writeAsStringSync('input');
    final output = File('${root.path}/output.wav');
    final runner = TaskProcessRunner();
    state.setTaskProcessRunnerForTest(runner);
    state.addTaskForTest(
      TaskInfo(
        id: owner,
        videoId: 'video',
        filename: 'input.wav',
        inputPath: input.path,
        outputPath: output.path,
        status: TaskStatus.processing,
        config: TranscodeConfig(),
      ),
    );
    final result = state.runPluginCallForTest(
      runner.createRun(),
      owner,
      appCall(input.path, output.path),
    );
    await resumed.future.timeout(const Duration(seconds: 5));
    expect(backend.isTaskRunning(owner), isFalse);
    state.cancelTask(owner);
    final cancel = bridge.requests.last;
    expect(cancel['action'], 'cancel');
    expect(cancel['params']['task_ids'], [owner]);
    expect(executions.map((r) => r['id']), [owner, owner]);
    for (final request in executions) {
      expect(jsonEncode(request['params']), isNot(contains(owner)));
    }
    bridge.replies.add(
      jsonEncode({
        'id': cancel['params']['task_ids'].single,
        'success': false,
        'error_code': 'cancelled',
      }),
    );
    expect((await result)['error'], contains('cancelled'));
    expect(output.existsSync(), isFalse);
  });

  test('actual AppState manager BackendClient binds current input and publishes only staged output', () async {
    final manager = await managerFor(
      (request) async => request.containsKey('host_response')
          ? {
              'operation': 'ffmpeg.execute',
              'arguments': ['-af', 'anull'],
            }
          : {
              'host_request': analysisRequest(),
              'continuation': {'stage': 'after'},
            },
    );
    final process = FakeProcess();
    addTearDown(process.dispose);
    final backend = BackendClient(process);
    final state = AppState.forPluginTest(
      manager: manager,
      backend: backend,
      capabilities: capabilities(),
    );
    addTearDown(state.dispose);
    state.config
      ..pluginsEnabled = true
      ..fluidCloudProgress = false
      ..islandProgress = false;
    final root = await Directory.systemTemp.createTemp('fpp-current-analysis-');
    addTearDown(() => root.delete(recursive: true));
    // Distinct source/current files prove that analysis uses the present chain.
    final inFile = File('${root.path}/upstream.wav')
      ..writeAsStringSync('upstream-media');
    final outFile = File('${root.path}/public.wav')
      ..writeAsStringSync('old-public');
    final reply = await state.runPluginCallForTest(
      TaskProcessRunner().createRun(),
      'parent-task',
      {
        'input': inFile.path,
        'output': outFile.path,
        'media_type': 'audio',
        'plugin': {
          'id': 'org.example.analysis',
          'node': 'analyze',
          'version': '1.0.0',
          'schema_version': 1,
        },
        'values': <String, dynamic>{},
      },
    );
    expect(reply['success'], isTrue);
    expect(outFile.readAsStringSync(), 'new-media');
    final analysis = process.calls.singleWhere((c) => c.$2 == 'plugin_analyze');
    expect(analysis.$1, 'parent-task');
    expect(analysis.$3.keys.toSet(), {
      'input',
      'input_type',
      'analysis',
      'timeout_ms',
    });
    expect(analysis.$3['input'], inFile.resolveSymbolicLinksSync());
    expect(
      process.calls.singleWhere((c) => c.$2 == 'plugin_ffmpeg').$3['output'],
      isNot(outFile.path),
    );
    expect(root.listSync().whereType<Directory>(), isEmpty);
  });
}
