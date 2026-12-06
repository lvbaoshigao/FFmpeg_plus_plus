import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/plugins/plugin_node_catalog.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../plugin_node_test.dart' as fixture;

const _deadline = Duration(seconds: 5);

Future<void> _until(bool Function() condition) async {
  final elapsed = Stopwatch()..start();
  while (!condition()) {
    if (elapsed.elapsed > _deadline) {
      throw TimeoutException('Condition not met');
    }
    await Future<void>.delayed(Duration.zero);
  }
}

class _Config extends ConfigService {
  @override
  Future<void> load() async {}
  @override
  Future<List<Map<String, dynamic>>> loadTaskHistory() async => [];
  @override
  Future<void> update(AppConfig Function(AppConfig) transform) async {
    transform(config);
  }
}

class _Process extends NativeProcessManager {
  _Process(this.manifest);
  final PluginManifest manifest;
  final readyStarted = Completer<void>();
  final ready = Completer<Map<String, dynamic>>();
  final rootStarted = Completer<void>();
  final calls = <String>[];
  Completer<void>? rootGate;
  Completer<void>? laterRootGate;
  Completer<void>? basicGate;
  Completer<void>? executeGate;
  final executeStarted = Completer<void>();
  final basicStarted = Completer<void>();
  bool running = false;
  bool rejectFirstRoot = false;

  @override
  bool get isRunning => running;
  @override
  Future<void> start(String path) async => running = true;
  @override
  Future<Map<String, dynamic>> waitForReady({
    Duration timeout = const Duration(seconds: 30),
  }) {
    if (!readyStarted.isCompleted) readyStarted.complete();
    return ready.future;
  }

  Map<String, dynamic> guest(String entry) => switch (entry) {
    'Basic_info' => manifest.basicInfo.toJson(),
    'Node_info' => {
      'nodes': manifest.nodes.map((node) => node.toJson()).toList(),
    },
    'Node_execute' => {'operation': 'audio.volume', 'decibels': 2},
    _ => throw StateError('Unexpected guest entry: $entry'),
  };

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String action,
    int timeoutSec, [
    Map<String, dynamic>? params,
  ]) async {
    calls.add(action);
    switch (action) {
      case 'plugin_capabilities':
        return {
          'success': true,
          'data': {'available': true},
        };
      case 'plugin_set_root':
        if (!rootStarted.isCompleted) rootStarted.complete();
        final rootNumber = calls
            .where((call) => call == 'plugin_set_root')
            .length;
        await (rootNumber == 1 ? rootGate : laterRootGate)?.future;
        if (rejectFirstRoot && rootNumber == 1) {
          return {'success': false, 'error': 'Old root configuration rejected'};
        }
        return {'success': true};
      case 'plugin_invoke':
        if (params!['entry'] == 'Basic_info') {
          if (!basicStarted.isCompleted) basicStarted.complete();
          await basicGate?.future;
        }
        if (params['entry'] == 'Node_execute') {
          if (!executeStarted.isCompleted) executeStarted.complete();
          await executeGate?.future;
        }
        return {'success': true, 'data': guest(params['entry'] as String)};
      default:
        return {'success': true};
    }
  }
}

class _State extends AppState {
  _State(this.process);
  final _Process process;
  final memory = _Config();
  @override
  NativeProcessManager get pythonProcess => process;
  @override
  ConfigService get configService => memory;
  @override
  Future<Map<String, dynamic>> recheckEnv() async => {'success': true};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory support;
  late _Process process;
  late _State state;
  late Completer<String> supportPath;
  late Completer<void> supportRequested;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('plugin-startup-');
    final manifest = fixture.fixture();
    process = _Process(manifest);
    state = _State(process);
    state.config.pluginsEnabled = true;
    supportPath = Completer<String>();
    supportRequested = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApplicationSupportDirectory') {
        if (!supportRequested.isCompleted) supportRequested.complete();
        return supportPath.future;
      }
      throw MissingPluginException(call.method);
    });
    // Write an enabled installation through the production storage and manager.
    final seed = PluginManager(
      root: Directory('${support.path}/plugins'),
      runtime: CallbackPluginRuntime(
        (path, entry, request, limits) async => process.guest(entry),
      ),
      appVersion: '6.0.0-beta3',
      catalog: PluginNodeCatalog(),
    );
    try {
      await seed.initialize();
      final archive = Archive();
      final json = utf8.encode(jsonEncode(manifest.toJson()));
      archive.addFile(ArchiveFile('manifest.json', json.length, json));
      archive.addFile(
        ArchiveFile('plugin.wasm', 8, [0, 97, 115, 109, 1, 0, 0, 0]),
      );
      await seed.installPackage(
        Uint8List.fromList(ZipEncoder().encode(archive)),
      );
      await seed.setFeatureEnabled(true);
      await seed.setEnabled(manifest.id, true);
    } finally {
      seed.dispose();
    }
  });

  tearDown(() async {
    if (!supportPath.isCompleted) supportPath.complete(support.path);
    if (!process.ready.isCompleted) process.ready.complete({'type': 'error'});
    if (process.rootGate?.isCompleted == false) process.rootGate!.complete();
    if (process.laterRootGate?.isCompleted == false) {
      process.laterRootGate!.complete();
    }
    if (process.basicGate?.isCompleted == false) process.basicGate!.complete();
    if (process.executeGate?.isCompleted == false) {
      process.executeGate!.complete();
    }
    state.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    PluginNodeCatalog.instance.clear();
    await support.delete(recursive: true);
  });

  Future<void> startReady() async {
    final startup = state.init('backend');
    supportPath.complete(support.path);
    await process.readyStarted.future.timeout(_deadline);
    process.ready.complete({'type': 'ready'});
    await startup.timeout(_deadline);
  }

  test(
    'saved plugins wait for backend ready before native configuration',
    () async {
      final startup = state.init('backend');
      await process.readyStarted.future.timeout(_deadline);
      supportPath.complete(support.path);
      await _until(() => state.plugins?.plugins.isNotEmpty == true);
      await Future<void>.delayed(Duration.zero);
      expect(process.calls, isEmpty);
      process.ready.complete({'type': 'ready'});
      await startup.timeout(_deadline);
      await _until(() => PluginNodeCatalog.instance.entries.isNotEmpty);
      expect(state.plugins!.featureEnabled, isTrue);
    },
  );

  test(
    'overlapping startup configuration preserves saved activation',
    () async {
      process.rootGate = Completer<void>();
      process.laterRootGate = Completer<void>();
      process.basicGate = Completer<void>();
      final startup = state.init('backend');
      await process.readyStarted.future.timeout(_deadline);
      supportPath.complete(support.path);
      await _until(() => state.plugins?.plugins.isNotEmpty == true);
      // Keep native configuration in flight across the ready announcement. The old
      // registry-completion path and ready path then both attempt activation.
      process.ready.complete({'type': 'ready'});
      await process.rootStarted.future.timeout(_deadline);
      await Future<void>.delayed(Duration.zero);
      process.rootGate!.complete();
      await process.basicStarted.future.timeout(_deadline);
      // Let the second root configuration cancel an activation that is already
      // validating Basic_info, rather than merely replacing a queued request.
      process.laterRootGate!.complete();
      await Future<void>.delayed(Duration.zero);
      process.basicGate!.complete();
      await startup.timeout(_deadline);
      await _until(
        () =>
            PluginNodeCatalog.instance.entries.isNotEmpty ||
            state.logEntries.any(
              (entry) => entry.message.contains('无法初始化插件运行时'),
            ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(state.plugins!.featureEnabled, isTrue);
      expect(state.plugins!.plugins.single.enabled, isTrue);
      expect(PluginNodeCatalog.instance.entries, hasLength(1));
      expect(
        process.calls.where((call) => call == 'plugin_set_root'),
        hasLength(1),
      );
      expect(
        await state.plugins!.invoke(process.manifest.id, 'Node_execute', {
          'node_id': 'volume',
          'params': {'gain': 2},
          'media_type': 'audio',
        }),
        {'operation': 'audio.volume', 'decibels': 2},
      );
    },
  );

  test('backend ready before the registry restores saved plugins', () async {
    final startup = state.init('backend');
    await supportRequested.future.timeout(_deadline);
    await process.readyStarted.future.timeout(_deadline);
    process.ready.complete({'type': 'ready'});
    supportPath.complete(support.path);
    await startup.timeout(_deadline);
    await _until(() => PluginNodeCatalog.instance.entries.isNotEmpty);
    expect(state.plugins!.plugins.single.lastError, isNull);
    expect(
      process.calls.where((call) => call == 'plugin_set_root'),
      hasLength(1),
    );
  });

  test(
    'native plugin handshake does not delay the application shell',
    () async {
      process.rootGate = Completer<void>();
      await startReady();
      await process.rootStarted.future.timeout(_deadline);
      expect(state.initialized, isTrue);
      expect(process.rootGate!.isCompleted, isFalse);
      final disabling = state.updateConfig(
        (config) => config..pluginsEnabled = false,
      );
      expect(state.plugins!.featureEnabled, isFalse);
      process.rootGate!.complete();
      await disabling.timeout(_deadline);
      expect(process.calls, isNot(contains('plugin_invoke')));
      expect(state.plugins!.plugins.single.enabled, isTrue);
      expect(PluginNodeCatalog.instance.entries, isEmpty);
    },
  );

  test(
    'rapid off then on during metadata activates the latest selection',
    () async {
      process.basicGate = Completer<void>();
      await startReady();
      await process.basicStarted.future.timeout(_deadline);
      final manager = state.plugins!;
      final disabling = state.updateConfig(
        (config) => config..pluginsEnabled = false,
      );
      expect(manager.featureEnabled, isFalse);
      expect(PluginNodeCatalog.instance.entries, isEmpty);
      final enabling = state.updateConfig(
        (config) => config..pluginsEnabled = true,
      );
      final settled = Future.wait([disabling, enabling]);
      process.basicGate!.complete();
      await settled.timeout(_deadline);
      await _until(() => PluginNodeCatalog.instance.entries.isNotEmpty);
      expect(state.plugins, same(manager));
      expect(manager.plugins.single.enabled, isTrue);
      expect(manager.plugins.single.lastError, isNull);
    },
  );

  test(
    'ready during a pending pre-ready configuration is reconciled',
    () async {
      state.config.pluginsEnabled = false;
      supportPath.complete(support.path);
      final startup = state.init('backend');
      await process.readyStarted.future.timeout(_deadline);
      var attached = false;
      state.addListener(() {
        final manager = state.plugins;
        if (attached || manager == null) return;
        attached = true;
        manager.addListener(() {
          // The pre-ready configuration disables the initialized manager before
          // yielding to its queued mutation. Announce ready in that exact gap.
          if (!process.ready.isCompleted) {
            process.ready.complete({'type': 'ready'});
          }
        });
      });
      final enabling = state.updateConfig(
        (config) => config..pluginsEnabled = true,
      );
      await Future.wait([startup, enabling]).timeout(_deadline);
      await _until(() => PluginNodeCatalog.instance.entries.isNotEmpty);
      expect(state.plugins!.featureEnabled, isTrue);
      expect(
        process.calls.where((call) => call == 'plugin_set_root'),
        hasLength(1),
      );
    },
  );

  test('obsolete root failure cannot disable a newer enable request', () async {
    process.rootGate = Completer<void>();
    process.rejectFirstRoot = true;
    await startReady();
    await process.rootStarted.future.timeout(_deadline);
    final disabling = state.updateConfig(
      (config) => config..pluginsEnabled = false,
    );
    final enabling = state.updateConfig(
      (config) => config..pluginsEnabled = true,
    );
    final settled = Future.wait([disabling, enabling]);
    process.rootGate!.complete();
    await settled.timeout(_deadline);
    await _until(() => PluginNodeCatalog.instance.entries.isNotEmpty);
    expect(state.plugins!.featureEnabled, isTrue);
    expect(state.plugins!.plugins.single.enabled, isTrue);
    expect(
      state.logEntries.where(
        (entry) => entry.message.contains('Old root configuration rejected'),
      ),
      isEmpty,
    );
  });

  test(
    'dispose during native configuration cannot reactivate or notify',
    () async {
      process.rootGate = Completer<void>();
      await startReady();
      await process.rootStarted.future.timeout(_deadline);
      var notifications = 0;
      state.addListener(() => notifications++);
      state.dispose();
      process.rootGate!.complete();
      await Future<void>.delayed(Duration.zero);
      expect(state.plugins, isNull);
      expect(PluginNodeCatalog.instance.entries, isEmpty);
      expect(process.calls, isNot(contains('plugin_invoke')));
      expect(notifications, 0);
    },
  );

  test(
    'dispose while registry directory is loading leaves no manager',
    () async {
      final startup = state.init('backend');
      await supportRequested.future.timeout(_deadline);
      await process.readyStarted.future.timeout(_deadline);
      state.dispose();
      supportPath.complete(support.path);
      process.ready.complete({'type': 'ready'});
      await startup.timeout(_deadline);
      await Future<void>.delayed(Duration.zero);
      expect(state.plugins, isNull);
      expect(process.calls, isEmpty);
      expect(PluginNodeCatalog.instance.entries, isEmpty);
    },
  );

  test(
    'failed registry loading can retry after the package is repaired',
    () async {
      final pluginRoot = Directory('${support.path}/plugins');
      final installedManifest = await pluginRoot
          .list(recursive: true)
          .where(
            (entity) =>
                entity is File && entity.path.endsWith('/manifest.json'),
          )
          .cast<File>()
          .first;
      final originalManifest = await installedManifest.readAsString();
      final registry = File('${pluginRoot.path}/registry.json');
      final originalRegistry = await registry.readAsString();
      await installedManifest.writeAsString('{}');
      await startReady();
      await _until(
        () => state.logEntries.any(
          (entry) => entry.message.startsWith('插件系统初始化失败:'),
        ),
      );
      await state.updateConfig((config) => config..pluginsEnabled = false);
      expect(state.plugins, isNull);
      expect(PluginNodeCatalog.instance.entries, isEmpty);
      expect(await registry.readAsString(), originalRegistry);
      await installedManifest.writeAsString(originalManifest);
      await state
          .updateConfig((config) => config..pluginsEnabled = true)
          .timeout(_deadline);
      expect(state.plugins!.plugins.single.enabled, isTrue);
      expect(state.plugins!.plugins.single.lastError, isNull);
      expect(PluginNodeCatalog.instance.entries, hasLength(1));
    },
  );

  test(
    'individual plugin and node changes notify AppState consumers',
    () async {
      await startReady();
      await _until(() => PluginNodeCatalog.instance.entries.isNotEmpty);
      final manager = state.plugins!;
      final observedRevisions = <int>[];
      state.addListener(
        () => observedRevisions.add(PluginNodeCatalog.instance.revision),
      );
      for (final enabled in [false, true]) {
        observedRevisions.clear();
        await manager.setNodeEnabled(process.manifest.id, 'volume', enabled);
        expect(
          observedRevisions,
          contains(PluginNodeCatalog.instance.revision),
        );
        expect(PluginNodeCatalog.instance.entries, hasLength(enabled ? 1 : 0));
      }
      for (final enabled in [false, true]) {
        observedRevisions.clear();
        await manager.setEnabled(process.manifest.id, enabled);
        expect(
          observedRevisions,
          contains(PluginNodeCatalog.instance.revision),
        );
        expect(PluginNodeCatalog.instance.entries, hasLength(enabled ? 1 : 0));
      }
    },
  );

  test(
    'switching off immediately revokes nodes and active invocations',
    () async {
      await startReady();
      await _until(() => PluginNodeCatalog.instance.entries.isNotEmpty);
      process.executeGate = Completer<void>();
      final manager = state.plugins!;
      final invocation = manager.invoke(process.manifest.id, 'Node_execute', {
        'node_id': 'volume',
        'params': {'gain': 2},
        'media_type': 'audio',
      });
      final rejected = expectLater(
        invocation,
        throwsA(
          isA<PluginException>().having(
            (error) => error.code,
            'code',
            anyOf('cancelled', 'feature_disabled'),
          ),
        ),
      );
      await process.executeStarted.future.timeout(_deadline);
      final disabling = state.updateConfig(
        (config) => config..pluginsEnabled = false,
      );
      expect(manager.featureEnabled, isFalse);
      expect(PluginNodeCatalog.instance.entries, isEmpty);
      process.executeGate!.complete();
      await Future.wait([disabling, rejected]).timeout(_deadline);
      expect(manager.plugins.single.enabled, isTrue);
      expect(manager.plugins.single.lastError, isNull);
    },
  );
}
