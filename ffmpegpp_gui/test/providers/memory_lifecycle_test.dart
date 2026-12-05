import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/plugins/plugin_node_catalog.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _deadline = Duration(seconds: 5);

class _MemoryConfig extends ConfigService {
  @override
  Future<void> load() async {}

  @override
  Future<List<Map<String, dynamic>>> loadTaskHistory() async => [];

  @override
  Future<void> saveTaskHistory(List<Map<String, dynamic>> entries) async {}

  @override
  Future<void> update(AppConfig Function(AppConfig) transform) async {
    transform(config);
  }
}

class _FailedProcess extends NativeProcessManager {
  @override
  Future<void> start(String serverPath) async {
    throw StateError('Backend unavailable');
  }
}

class _Request {
  _Request(this.id);
  final String id;
  final result = Completer<Map<String, dynamic>>();

  void finish({bool success = true}) {
    if (!result.isCompleted) {
      result.complete({'success': success, 'data': <String, dynamic>{}});
    }
  }
}

class _ControlledProcess extends NativeProcessManager {
  final requests = <_Request>[];
  final _arrivals = <Completer<_Request>>[];

  Future<_Request> requestAt(int index) {
    while (_arrivals.length <= index) {
      _arrivals.add(Completer<_Request>());
    }
    return _arrivals[index].future.timeout(_deadline);
  }

  @override
  bool get isRunning => true;

  @override
  Future<Map<String, dynamic>> requestWithId(
    String id,
    String action, [
    Map<String, dynamic>? params,
  ]) {
    final request = _Request(id);
    final index = requests.length;
    requests.add(request);
    while (_arrivals.length <= index) {
      _arrivals.add(Completer<_Request>());
    }
    _arrivals[index].complete(request);
    return request.result.future;
  }

  @override
  Future<Map<String, dynamic>> resume(List<String> taskIds) async => {
    'success': true,
  };

  @override
  void cancel([List<String>? taskIds]) {
    // Cancellation deliberately leaves the native response in flight.
  }

  void finishAll() {
    for (final request in requests) {
      request.finish(success: false);
    }
  }
}

class _State extends AppState {
  _State(this.process);
  final NativeProcessManager process;
  final memory = _MemoryConfig();

  @override
  NativeProcessManager get pythonProcess => process;

  @override
  ConfigService get configService => memory;
}

TaskInfo _task(Directory root, String id) => TaskInfo(
  id: id,
  videoId: 'source',
  filename: '$id.mp4',
  inputPath: '${root.path}/source.mp4',
  outputPath: '${root.path}/$id.mp4',
  config: TranscodeConfig(),
);

Future<void> _waitUntil(AppState state, bool Function() predicate) async {
  final done = Completer<void>();
  void check() {
    if (predicate() && !done.isCompleted) done.complete();
  }

  state.addListener(check);
  try {
    check();
    await done.future.timeout(_deadline);
  } finally {
    state.removeListener(check);
  }
}

Uint8List _metadataPackage() {
  const manifest = PluginManifest(
    id: 'org.example.memory',
    appVersion: '>=6.0.0-beta2 <7.0.0',
    basicInfo: PluginBasicInfo(
      name: 'Memory lifecycle fixture',
      version: '1.0.0',
      isPreview: false,
      summary: 'Metadata-only package without native execution',
    ),
  );
  final bytes = utf8.encode(jsonEncode(manifest.toJson()));
  final archive = Archive()
    ..addFile(ArchiveFile('manifest.json', bytes.length, bytes));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'disabled startup defers plugins until first enable and preserves management',
    () async {
      final root = await Directory.systemTemp.createTemp('lazy-plugins-');
      final state = _State(_FailedProcess());
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final previousMobile = debugIsMobilePlatformOverride;
      debugIsMobilePlatformOverride = false;
      var supportRequests = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getApplicationSupportDirectory') {
          supportRequests++;
          return root.path;
        }
        throw MissingPluginException(call.method);
      });
      addTearDown(() async {
        state.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        debugIsMobilePlatformOverride = previousMobile;
        PluginNodeCatalog.instance.clear();
        await root.delete(recursive: true);
      });

      await state.init('unavailable-test-backend');
      expect(state.initialized, isTrue);
      expect(state.envOk, isFalse);
      expect(state.plugins, isNull);
      expect(supportRequests, 0);
      expect(await Directory('${root.path}/plugins').exists(), isFalse);

      await state.updateConfig((config) => config..pluginsEnabled = true);
      final manager = state.plugins!;
      expect(supportRequests, 1);
      expect(manager.featureEnabled, isFalse);
      final installed = await manager.installPackage(_metadataPackage());
      expect(installed.manifest.id, 'org.example.memory');
      expect(manager.plugins, hasLength(1));

      await state.updateConfig((config) => config..pluginsEnabled = false);
      expect(state.plugins, same(manager));
      expect(manager.plugins.single.manifest.id, installed.manifest.id);
      expect(manager.featureEnabled, isFalse);
      expect(PluginNodeCatalog.instance.entries, isEmpty);
      expect(supportRequests, 1);
    },
  );

  test('repeated pending cancellation does not retain task identities', () async {
    final root = await Directory.systemTemp.createTemp('pending-cancel-');
    final state = _State(_ControlledProcess());
    addTearDown(() async {
      state.dispose();
      await root.delete(recursive: true);
    });

    for (var index = 0; index < 256; index++) {
      final id = 'pending-$index';
      state.addTaskForTest(_task(root, id));
      state.cancelTask(id);
      expect(state.tasks.single.status, TaskStatus.cancelled);
      state.clearCompletedTasks();
    }
    expect(state.tasks, isEmpty);
    expect(state.processing, isFalse);
    expect(state.cancellationTombstoneCountForTest, 0);
  });

  test('removed running cancellations retain guards only until native drain', () async {
    final root = await Directory.systemTemp.createTemp('running-cancel-');
    final process = _ControlledProcess();
    final state = _State(process);
    final finished = <String>[];
    state.onTaskFinished = (name, _) => finished.add(name);
    addTearDown(() async {
      process.finishAll();
      await _waitUntil(state, () => !state.processing);
      state.dispose();
      await root.delete(recursive: true);
    });

    for (var index = 0; index < 24; index++) {
      final id = 'running-$index';
      state.addTaskForTest(_task(root, id));
      await state.processNextTask();
      final request = await process.requestAt(index);
      state.cancelTask(id);
      expect(state.cancellationTombstoneCountForTest, 1);
      if (index.isEven) {
        state.removeTask(id);
      } else {
        state.clearCompletedTasks();
      }
      expect(state.tasks, isEmpty);
      expect(state.processing, isTrue);
      expect(state.isTaskRunActiveForTest(id), isTrue);
      expect(state.cancellationTombstoneCountForTest, 1);

      request.finish();
      await _waitUntil(state, () => !state.processing);
      expect(state.isTaskRunActiveForTest(id), isFalse);
      expect(state.cancellationTombstoneCountForTest, 0);
    }
    expect(finished, isEmpty);
  });

  test('a removed run cannot overwrite or block a replacement with the same id', () async {
    final root = await Directory.systemTemp.createTemp('reused-task-id-');
    final process = _ControlledProcess();
    final state = _State(process)..config.maxConcurrentTasks = 1;
    final finished = <TaskStatus>[];
    state.onTaskFinished = (_, status) => finished.add(status);
    addTearDown(() async {
      process.finishAll();
      await _waitUntil(state, () => !state.processing);
      state.dispose();
      await root.delete(recursive: true);
    });

    state.addTaskForTest(_task(root, 'reused'));
    await state.processNextTask();
    final oldRequest = await process.requestAt(0);
    state.removeTask('reused');
    state.addTaskForTest(_task(root, 'reused'));
    await state.processNextTask();
    expect(process.requests, hasLength(1));
    expect(state.tasks.single.status, TaskStatus.pending);
    expect(state.cancellationTombstoneCountForTest, 1);

    oldRequest.finish();
    final replacement = await process.requestAt(1);
    expect(replacement.id, 'reused');
    expect(state.tasks.single.status, TaskStatus.processing);
    expect(state.cancellationTombstoneCountForTest, 0);
    expect(finished, isEmpty);

    replacement.finish();
    await _waitUntil(state, () => !state.processing);
    expect(state.tasks.single.status, TaskStatus.completed);
    expect(finished, [TaskStatus.completed]);
    expect(state.cancellationTombstoneCountForTest, 0);
  });
}
