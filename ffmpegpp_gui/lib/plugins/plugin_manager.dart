import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'plugin_analysis.dart';
import 'plugin_contributions.dart';
import 'plugin_execution.dart';
import 'plugin_icon_pack.dart';
import 'plugin_language_pack.dart';
import 'plugin_manifest.dart';
import 'plugin_node_catalog.dart';
import 'plugin_permissions.dart';
import 'plugin_runtime.dart';
import 'plugin_skill_pack.dart';
import 'plugin_storage.dart' hide validatePluginRelativePath;
import 'plugin_storage.dart' as storage_paths show validatePluginRelativePath;
import 'plugin_wallpaper.dart';

export 'plugin_runtime.dart';

class InstalledPlugin {
  final PluginManifest manifest;
  final bool enabled;
  final Set<String> grantedPermissions;
  final Set<String> enabledNodeIds;
  final bool hasRollback;
  final String? lastError;
  InstalledPlugin({
    required this.manifest,
    this.enabled = false,
    Set<String> grantedPermissions = const {},
    Set<String>? enabledNodeIds,
    this.hasRollback = false,
    this.lastError,
  }) : grantedPermissions = Set.unmodifiable(grantedPermissions),
       enabledNodeIds = Set.unmodifiable(
         enabledNodeIds ?? manifest.nodes.map((node) => node.id).toSet(),
       );

  bool isNodeEnabled(String nodeId) => enabledNodeIds.contains(nodeId);
}

class PluginPackageInspection {
  final PluginManifest manifest;
  final List<String> filePaths;
  final bool hasModule;
  final int compressedSize;
  final int expandedSize;
  PluginPackageInspection({
    required this.manifest,
    required List<String> filePaths,
    required this.hasModule,
    required this.compressedSize,
    required this.expandedSize,
  }) : filePaths = List.unmodifiable(filePaths);
}

/// Lifecycle owner: initialization reads declarations only. Executable metadata
/// is rechecked before a saved enabled selection becomes available for execution.
class PluginManager extends ChangeNotifier {
  final Directory root;
  final PluginRuntime runtime;
  final String appVersion;
  final PluginLocaleProvider? localeProvider;
  final void Function(PluginLogEvent event)? onLog;
  final PluginStorage _storage;
  late final PluginPermissionHost _host;
  final PluginNodeCatalog _catalog;
  final Map<String, PluginStoredRecord> _records = {};
  final Map<String, int> _epochs = {};
  final Set<String> _verified = {};
  final Map<String, String> _suspendedVerifiedVersions = {};
  List<InstalledPlugin> _snapshot = const [];
  Future<void> _mutationTail = Future.value();
  bool _initialized = false;
  bool _featureEnabled = false;
  bool _runtimeAvailable = true;
  bool _disposed = false;
  int _featureRequest = 0;
  PluginExecutionCapabilities _executionCapabilities =
      const PluginExecutionCapabilities();
  final Map<String, Set<void Function()>> _analysisCancellations = {};

  /// Backend/tool changes synchronously revoke every invocation's snapshot.
  void setExecutionCapabilities(PluginExecutionCapabilities capabilities) {
    if (pluginJsonEqual(
      _executionCapabilities.toRequestHost(includeAnalysis: true),
      capabilities.toRequestHost(includeAnalysis: true),
    )) {
      return;
    }
    _executionCapabilities = capabilities;
    for (final id in _records.keys) {
      _epochs[id] = (_epochs[id] ?? 0) + 1;
      _cancelAnalyses(id);
    }
  }

  void _cancelAnalyses(String id) {
    for (final cancel
        in _analysisCancellations[id]?.toList() ?? <void Function()>[]) {
      try {
        cancel();
      } catch (_) {
        /* Epoch revocation remains authoritative. */
      }
    }
  }

  PluginManager({
    required this.root,
    required this.runtime,
    required this.appVersion,
    this.localeProvider,
    this.onLog,
    PluginStorage? storage,
    PluginPermissionHost? permissionHost,
    PluginNodeCatalog? catalog,
  }) : _storage = storage ?? PluginStorage(root),
       _catalog = catalog ?? PluginNodeCatalog.instance {
    _host = permissionHost ?? PluginPermissionHost(_storage);
    PluginVersion.parse(appVersion);
  }

  /// Current UI language; each call captures it for all continuation rounds.
  PluginHostLocale get hostLocale =>
      PluginHostLocale.fromLocale(localeProvider?.call() ?? 'en');
  String get locale => hostLocale.locale;
  String get language => hostLocale.language;

  bool get featureEnabled => _featureEnabled;
  bool get runtimeAvailable => _runtimeAvailable;
  List<InstalledPlugin> get plugins => _snapshot;

  /// Capture before invoking, then check again immediately before applying a
  /// returned operation in an asynchronous application task.
  int generation(String id) => _epochs[id] ?? 0;
  bool isActive(String id, {int? generation}) {
    if (!_featureEnabled ||
        _disposed ||
        _records[id]?.enabled != true ||
        !_verified.contains(id) ||
        (generation != null && generation != (_epochs[id] ?? 0))) {
      return false;
    }
    try {
      _validateDependencies(id, _records, requireVerified: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  bool _requiresRuntime(String id, [Set<String>? visited]) {
    final seen = visited ?? <String>{};
    if (!seen.add(id)) return false;
    final record = _records[id];
    if (record == null) return false;
    final manifest = _manifest(record);
    return manifest.modulePath != null ||
        manifest.dependencies.any(
          (dependency) => _requiresRuntime(dependency.id, seen),
        );
  }

  InstalledPlugin? plugin(String id) {
    for (final item in _snapshot) {
      if (item.manifest.id == id) return item;
    }
    return null;
  }

  Future<Uint8List?> iconBytes(String id) async {
    final record = _records[id];
    final path = record == null ? null : _manifest(record).basicInfo.iconPath;
    if (record == null || path == null) return null;
    return _storage.readPackageFile(
      record.version,
      path,
      maxBytes: pluginMaxIconBytes,
    );
  }

  /// A validated immutable snapshot, available while the plugin is disabled.
  Map<String, dynamic> readSettings(String pluginId) {
    _requireInitialized();
    final record = _record(pluginId);
    return _settingsValues(_manifest(record), record.settings);
  }

  /// Applies a patch; omitted fields keep their current value. All supplied keys
  /// and values are checked before the atomic host-registry commit.
  Future<Map<String, dynamic>> updateSettings(
    String pluginId,
    Map<String, dynamic> values,
  ) {
    final patch = Map<String, dynamic>.of(values);
    _epochs[pluginId] = generation(pluginId) + 1;
    _cancelAnalyses(pluginId);
    return _mutate(() async {
      _requireInitialized();
      final record = _record(pluginId);
      final manifest = _manifest(record);
      final settings = _settingsValues(manifest, {
        ...record.settings,
        ...patch,
      });
      final next = Map<String, PluginStoredRecord>.of(_records);
      next[pluginId] = _copy(
        record,
        enabled: record.enabled,
        settings: settings,
        lastError: record.lastError,
      );
      await _commit(next);
      return settings;
    });
  }

  Future<Map<String, dynamic>> resetSettings(String pluginId) {
    _epochs[pluginId] = generation(pluginId) + 1;
    _cancelAnalyses(pluginId);
    return _mutate(() async {
      _requireInitialized();
      final record = _record(pluginId);
      final settings = _settingsValues(_manifest(record), const {});
      final next = Map<String, PluginStoredRecord>.of(_records);
      next[pluginId] = _copy(
        record,
        enabled: record.enabled,
        settings: settings,
        lastError: record.lastError,
      );
      await _commit(next);
      return settings;
    });
  }

  /// Reads a member of the selected immutable package, never an arbitrary path.
  Future<Uint8List> readPackageAsset(
    String pluginId,
    String relativePath, {
    int maxBytes = 16 * 1024 * 1024,
  }) {
    _requireInitialized();
    if (maxBytes < 1 || maxBytes > 16 * 1024 * 1024) {
      throw const PluginException(
        'Invalid package asset byte limit.',
        code: 'resource_size',
      );
    }
    return _storage.readPackageFile(
      _record(pluginId).version,
      relativePath,
      maxBytes: maxBytes,
    );
  }

  Future<void> initialize() => _mutate(
    () => _logOperation('load', () async {
      if (_initialized) return;
      await _storage.initialize();
      final records = await _storage.load();
      final loaded = <String, PluginStoredRecord>{};
      for (final record in records) {
        final manifest = _manifest(record);
        _validateContributions(manifest);
        final declaredNodeIds = manifest.nodes.map((node) => node.id).toSet();
        if (!declaredNodeIds.containsAll(record.disabledNodeIds)) {
          throw const PluginException(
            'Stored node settings do not match the installed manifest.',
            code: 'invalid_storage',
          );
        }
        await _storage.validateVersion(record.version);
        if (record.previousVersion != null) {
          final previous = PluginManifest.fromJson(
            record.previousVersion!.manifest,
          );
          if (previous.id != manifest.id) {
            throw const PluginException(
              'Rollback plugin identity does not match.',
            );
          }
        }
        PluginPermissionHost.validateGrants(
          manifest.permissions,
          record.grantedPermissions,
        );
        _validateRequiredCapabilities(manifest);
        final settings = _settingsValues(manifest, record.settings);
        loaded[manifest.id] = _copy(
          record,
          enabled: record.enabled,
          settings: settings,
          lastError: record.lastError,
        );
      }
      _records.addAll(loaded);
      _initialized = true;
      _publish();
    }),
  );

  /// Data-only packages remain available when the native WASM backend is offline.
  Future<void> setFeatureEnabled(bool enabled, {bool runtimeAvailable = true}) {
    final request = ++_featureRequest;
    _runtimeAvailable = runtimeAvailable;
    if (enabled && !runtimeAvailable) {
      _suspend(_records.keys.where((id) => _requiresRuntime(id)));
      _publish();
    }
    if (!enabled) {
      _featureEnabled = false;
      _suspend(_records.keys);
      _suspendedVerifiedVersions.clear();
      _publish();
    }
    return _mutate(() async {
      _requireInitialized();
      if (request != _featureRequest || !enabled) return;
      _featureEnabled = true;
      _verified.clear();
      _suspendedVerifiedVersions.clear();
      final next = Map<String, PluginStoredRecord>.of(_records);
      final pending = next.values
          .where(
            (record) =>
                record.enabled &&
                (_runtimeAvailable || !_requiresRuntime(record.id)),
          )
          .map((record) => record.id)
          .toSet();
      while (pending.isNotEmpty) {
        var progress = false;
        for (final id in pending.toList()) {
          final manifest = _manifest(next[id]!);
          if (manifest.dependencies.any(
            (dependency) => pending.contains(dependency.id),
          )) {
            continue;
          }
          try {
            _checkFeatureRequest(request);
            _validateDependencies(id, next, requireVerified: true);
            final epoch = _epochs[id] ?? 0;
            await _checkMetadata(next[id]!, () {
              _checkFeatureRequest(request);
              _checkEpoch(id, epoch);
            });
            _verified.add(id);
          } catch (error) {
            _checkFeatureRequest(request);
            next[id] = _copy(
              next[id]!,
              enabled: false,
              clearGrants: true,
              lastError: _safeError(error),
            );
          }
          pending.remove(id);
          progress = true;
        }
        if (!progress) {
          for (final id in pending) {
            next[id] = _copy(
              next[id]!,
              enabled: false,
              clearGrants: true,
              lastError: 'Cyclic plugin dependencies.',
            );
          }
          pending.clear();
        }
      }
      _checkFeatureRequest(request);
      try {
        await _commit(next);
      } catch (_) {
        _verified.clear();
        _publish();
        rethrow;
      }
    });
  }

  Future<PluginPackageInspection> inspectPackage(Uint8List bytes) async {
    final contents = decodePluginPackage(Uint8List.fromList(bytes));
    final manifest = await _validatePackage(contents);
    return PluginPackageInspection(
      manifest: manifest,
      filePaths: contents.files.keys.toList()..sort(),
      hasModule: manifest.modulePath != null,
      compressedSize: contents.compressedSize,
      expandedSize: contents.expandedSize,
    );
  }

  Future<InstalledPlugin> installPackage(Uint8List bytes) {
    final input = Uint8List.fromList(bytes);
    return _mutate(
      () => _logOperation('install', () async {
        _requireInitialized();
        final contents = decodePluginPackage(input);
        final manifest = await _validatePackage(contents);
        final old = _records[manifest.id];
        if (old == null && _records.length >= 256) {
          throw const PluginException('Plugin installation limit reached.');
        }
        if (old != null &&
            PluginVersion.parse(manifest.version)
                    .compareTo(PluginVersion.parse(_manifest(old).version)) <=
                0) {
          throw const PluginException(
            'Only a newer plugin version can replace an installation; use rollback to restore a version.',
            code: 'version_not_newer',
          );
        }
        final suspended = _suspend(_affected(manifest.id));
        _publish();
        PluginStoredVersion? staged;
        try {
          staged = await _storage.stagePackage(contents, manifest.modulePath);
          final next = Map<String, PluginStoredRecord>.of(_records);
          next[manifest.id] = PluginStoredRecord(
            version: staged,
            previousVersion: old?.version,
            settings: _settingsValues(
              manifest,
              old?.settings ?? const {},
              reconcile: true,
            ),
          );
          _disableDependents(
            next,
            manifest.id,
            'Dependency was upgraded; review and re-enable this plugin.',
          );
          await _commit(next);
        } catch (_) {
          _resume(suspended);
          if (staged != null) {
            await _bestEffort(() => _storage.removeVersion(staged!));
          }
          rethrow;
        }
        if (old?.previousVersion != null) {
          await _bestEffort(
            () => _storage.removeVersion(old!.previousVersion!),
          );
        }
        return plugin(manifest.id)!;
      }),
    );
  }

  Future<void> setEnabled(
    String id,
    bool enabled, {
    bool previewAcknowledged = false,
    Set<String> grantedPermissions = const {},
  }) {
    final grants = Set<String>.of(grantedPermissions);
    final suspended = _suspend(_affected(id));
    final epoch = _epochs[id] ?? 0;
    _publish();
    return _mutate(
      () => _logOperation(enabled ? 'enable' : 'disable', () async {
        _requireInitialized();
        final record = _record(id);
        final next = Map<String, PluginStoredRecord>.of(_records);
        try {
          if (!enabled) {
            next[id] = _copy(record, enabled: false, clearGrants: true);
            _disableDependents(next, id, 'A required plugin was disabled.');
          } else {
            _requireFeature();
            final manifest = _manifest(record);
            if (manifest.isPreview && !previewAcknowledged) {
              throw const PluginException(
                'Preview plugins require an explicit stability warning acknowledgement.',
                code: 'preview_acknowledgement',
              );
            }
            PluginPermissionHost.validateGrants(manifest.permissions, grants);
            next[id] = _copy(record, enabled: true, grantedPermissions: grants);
            _validateDependencies(id, next, requireVerified: true);
            _checkEpoch(id, epoch);
            await _checkMetadata(record, () {
              _requireFeature();
              _checkEpoch(id, epoch);
            });
            _checkEpoch(id, epoch);
            _requireFeature();
            await _commit(next);
            _checkEpoch(id, epoch);
            _requireFeature();
            _verified.add(id);
            _resume(suspended);
            return;
          }
          await _commit(next);
        } catch (error) {
          _resume(suspended);
          if (!_disposed) {
            final failed = Map<String, PluginStoredRecord>.of(_records);
            failed[id] = _copy(
              record,
              enabled: record.enabled,
              lastError: _safeError(error),
            );
            await _bestEffort(() => _commit(failed));
          }
          rethrow;
        }
      }, pluginId: id),
    );
  }

  Future<void> setNodeEnabled(String pluginId, String nodeId, bool enabled) {
    final suspended = _suspend({pluginId});
    _publish();
    return _mutate(() async {
      try {
        _requireInitialized();
        final record = _record(pluginId);
        final manifest = _manifest(record);
        if (!manifest.nodes.any((node) => node.id == nodeId)) {
          throw const PluginException(
            'The node is not declared by this plugin.',
            code: 'undeclared_node',
          );
        }
        final disabled = Set<String>.of(record.disabledNodeIds);
        final wasEnabled = !disabled.contains(nodeId);
        if (wasEnabled == enabled) {
          _resume(suspended);
          return;
        }
        if (enabled) {
          disabled.remove(nodeId);
        } else {
          disabled.add(nodeId);
        }
        final next = Map<String, PluginStoredRecord>.of(_records);
        next[pluginId] = _copy(
          record,
          enabled: record.enabled,
          disabledNodeIds: disabled,
        );
        await _commit(next);
        _resume(suspended);
      } catch (_) {
        _resume(suspended);
        rethrow;
      }
    });
  }

  /// Metadata inspection grants no capabilities and cannot issue continuations.
  Future<void> selfCheck(String id) async {
    _requireInitialized();
    _requireFeature();
    final record = _record(id);
    final epoch = _epochs[id] ?? 0;
    await _checkMetadata(record, () {
      _requireFeature();
      _checkEpoch(id, epoch);
    });
  }

  Future<void> uninstall(String id) {
    final suspended = _suspend(_affected(id));
    _publish();
    return _mutate(() async {
      _requireInitialized();
      final record = _record(id);
      final next = Map<String, PluginStoredRecord>.of(_records)..remove(id);
      _disableDependents(next, id, 'A required plugin was uninstalled.');
      try {
        await _commit(next);
      } catch (_) {
        _resume(suspended);
        rethrow;
      }
      await _bestEffort(() => _storage.removeVersion(record.version));
      if (record.previousVersion != null) {
        await _bestEffort(
          () => _storage.removeVersion(record.previousVersion!),
        );
      }
      await _bestEffort(() => _storage.removeData(id));
    });
  }

  Future<void> rollback(String id) {
    final suspended = _suspend(_affected(id));
    _publish();
    return _mutate(() async {
      _requireInitialized();
      final record = _record(id);
      final previous = record.previousVersion;
      if (previous == null) {
        _resume(suspended);
        throw const PluginException('No previous plugin version is available.');
      }
      try {
        await _storage.validateVersion(previous);
        final manifest = PluginManifest.fromJson(previous.manifest);
        if (manifest.id != id) {
          throw const PluginException(
            'Rollback plugin identity does not match.',
          );
        }
        final next = Map<String, PluginStoredRecord>.of(_records);
        next[id] = PluginStoredRecord(
          version: previous,
          previousVersion: record.version,
          settings: _settingsValues(manifest, record.settings, reconcile: true),
        );
        _disableDependents(
          next,
          id,
          'Dependency was rolled back; review and re-enable this plugin.',
        );
        await _commit(next);
      } catch (_) {
        _resume(suspended);
        rethrow;
      }
    });
  }

  Future<Map<String, dynamic>> invoke(
    String pluginId,
    String entry,
    Map<String, dynamic> request, {
    String? taskId,
    bool Function()? isCancelled,
    PluginAnalysisContext? analysisContext,
  }) async {
    _requireInitialized();
    _requireFeature();
    final record = _record(pluginId);
    if (!record.enabled || !_verified.contains(pluginId)) {
      throw const PluginException(
        'Plugin is disabled or has not passed metadata checks.',
        code: 'plugin_disabled',
      );
    }
    _validateDependencies(pluginId, _records, requireVerified: true);
    if (!const {
      'Basic_info',
      'Node_info',
      'Node_editor_add',
      'Node_execute',
    }.contains(entry)) {
      throw const PluginException(
        'Unsupported plugin entry point.',
        code: 'invalid_entry',
      );
    }
    final manifest = _manifest(record);
    if (manifest.modulePath == null) {
      throw const PluginException(
        'This package contains data only.',
        code: 'data_only',
      );
    }
    final epoch = _epochs[pluginId] ?? 0;
    String? invocationNodeId;
    void checkActive() {
      _requireFeature();
      _checkEpoch(pluginId, epoch);
      if (_disposed ||
          isCancelled?.call() == true ||
          _records[pluginId]?.enabled != true ||
          !_verified.contains(pluginId)) {
        throw const PluginException(
          'Plugin invocation was cancelled.',
          code: 'cancelled',
        );
      }
      if (invocationNodeId != null &&
          _records[pluginId]?.disabledNodeIds.contains(invocationNodeId) ==
              true) {
        throw const PluginException(
          'The selected plugin node is disabled.',
          code: 'node_disabled',
        );
      }
      _validateDependencies(pluginId, _records, requireVerified: true);
      analysisContext?.checkActive();
    }

    _validateRequiredCapabilities(manifest, executable: true);
    final executionCapabilities = _executionCapabilities;
    final boundAnalysis =
        entry == 'Node_execute' &&
            manifest.requiredCapabilities.contains(
              pluginMediaAnalysisCapability,
            )
        ? analysisContext
        : null;
    if (entry == 'Node_execute' &&
        manifest.requiredCapabilities.contains(pluginMediaAnalysisCapability) &&
        boundAnalysis == null) {
      throw const PluginException(
        'Current input analysis binding is unavailable.',
        code: 'capability_unavailable',
      );
    }
    final settingsSnapshot = _settingsValues(manifest, record.settings);
    final callerRequest = Map<String, dynamic>.of(request)..remove('settings');
    final baseRequest = _withHostLocale(_copyJson(callerRequest), hostLocale)
      ..['settings'] = settingsSnapshot
      ..remove('continuation')
      ..remove('host_response');
    baseRequest['api_version'] = 1;
    baseRequest['plugin_id'] = pluginId;
    // Replace runtime authority from internal state. Caller/saved JSON cannot
    // supply capabilities or an analyzer binding, even on metadata entries.
    final host = Map<String, dynamic>.from(baseRequest['host'] as Map)
      ..remove('media_analysis');
    if (entry == 'Node_execute') {
      host.addAll(
        executionCapabilities.toRequestHost(
          includeAnalysis: boundAnalysis != null,
        ),
      );
    } else {
      host.addAll(PluginHostCapabilities.toJson());
    }
    baseRequest['host'] = host;
    if (entry == 'Node_execute' || entry == 'Node_editor_add') {
      final nodeId = baseRequest['node_id'];
      final definition = manifest.nodes
          .where((node) => node.id == nodeId)
          .firstOrNull;
      if (definition == null) {
        throw const PluginException(
          'The plugin node was not declared.',
          code: 'undeclared_node',
        );
      }
      invocationNodeId = nodeId as String;
      if (record.disabledNodeIds.contains(invocationNodeId)) {
        throw const PluginException(
          'The selected plugin node is disabled.',
          code: 'node_disabled',
        );
      }
      if (entry == 'Node_execute') {
        final params = baseRequest['params'];
        if (params is! Map<String, dynamic>) {
          throw const PluginException('Node params must be an object.');
        }
        baseRequest['params'] = definition.validateValues(params);
        if (!definition.inputTypes.contains(baseRequest['media_type'])) {
          throw const PluginException(
            'The plugin node does not accept this media type.',
          );
        }
      }
    }
    final modulePath = await _modulePath(record, manifest, checkActive);
    checkActive();
    final budget = PluginInvocationBudget(manifest.limits.timeMs);
    final cancelAnalysis = boundAnalysis?.cancel;
    if (cancelAnalysis != null) {
      (_analysisCancellations[pluginId] ??= {}).add(cancelAnalysis);
    }
    try {
      var currentRequest = baseRequest;
      while (true) {
        if (boundAnalysis?.waitUntilResumed case final wait?) {
          await wait(checkActive);
          budget.check(checkActive);
        }
        budget.check(checkActive);
        final response = await _invokeBounded(
          modulePath,
          entry,
          currentRequest,
          manifest.limits,
          budget,
          checkActive,
          taskId: entry == 'Node_execute' ? taskId : null,
        );
        final hostRequest = response['host_request'];
        if (hostRequest == null) {
          if (entry == 'Node_editor_add') {
            _validateEditorResponse(manifest, baseRequest['node_id'], response);
          }
          budget.check(checkActive);
          return response;
        }
        if (entry != 'Node_execute' ||
            hostRequest is! Map<String, dynamic> ||
            !response.containsKey('continuation') ||
            response.keys.any(
              (key) => key != 'host_request' && key != 'continuation',
            )) {
          throw const PluginException(
            'Invalid or disallowed host continuation.',
            code: 'invalid_host_request',
          );
        }
        final hostResponse = hostRequest['method'] == 'media.analyze'
            ? await const PluginAnalysisHost().execute(
                request: hostRequest,
                continuation: response['continuation'],
                capabilities: executionCapabilities.analysis,
                context: boundAnalysis,
                budget: budget,
                checkActive: checkActive,
              )
            : await _host.execute(
                pluginId,
                hostRequest,
                manifest.permissions,
                record.grantedPermissions,
                budget,
                checkActive,
              );
        budget.check(checkActive);
        currentRequest = {
          ...baseRequest,
          'continuation': response['continuation'],
          'host_response': hostResponse,
        };
      }
    } finally {
      if (cancelAnalysis != null) {
        _analysisCancellations[pluginId]?.remove(cancelAnalysis);
        if (_analysisCancellations[pluginId]?.isEmpty == true) {
          _analysisCancellations.remove(pluginId);
        }
      }
    }
  }

  Future<PluginManifest> _validatePackage(
    PluginPackageContents contents,
  ) async {
    final manifest = PluginManifest.fromJson(contents.manifest);
    _validateContributions(manifest);
    _validateRequiredCapabilities(manifest);
    _settingsValues(manifest, const {});
    final wallpapers = <String>{
      for (final theme in manifest.themes)
        if (PluginThemePreset.fromJson(theme).wallpaperPath
            case final String path)
          path,
    };
    var wallpaperBytes = 0;
    for (final path in wallpapers) {
      storage_paths.validatePluginRelativePath(path);
      final bytes = contents.files[path];
      if (bytes == null || bytes.isEmpty || bytes.length > 16 * 1024 * 1024) {
        throw const PluginException(
          'Declared wallpaper is missing or exceeds 16 MiB.',
          code: 'invalid_wallpaper',
        );
      }
      wallpaperBytes += bytes.length;
      if (wallpaperBytes > 32 * 1024 * 1024) {
        throw const PluginException(
          'Declared wallpapers exceed the 32 MiB resource budget.',
          code: 'resource_size',
        );
      }
      try {
        await validatePluginWallpaperBytes(bytes, path: path);
      } catch (_) {
        throw const PluginException(
          'Declared wallpaper could not be decoded within host limits.',
          code: 'invalid_wallpaper',
        );
      }
    }
    for (final json in manifest.iconPacks) {
      final pack = PluginIconPack.fromJson(json);
      for (final path in pack.icons.values) {
        storage_paths.validatePluginRelativePath(path);
      }
      validatePluginIconPackAssets(pack, contents.files);
    }
    final module = manifest.modulePath;
    if (module != null) {
      storage_paths.validatePluginRelativePath(module);
      final bytes = contents.files[module];
      if (bytes == null ||
          bytes.length < 8 ||
          bytes.length > pluginMaxModuleBytes ||
          !pluginJsonEqual(bytes.sublist(0, 8), [
            0,
            97,
            115,
            109,
            1,
            0,
            0,
            0,
          ])) {
        throw const PluginException(
          'The declared module is missing or is not a WASM32 binary.',
          code: 'invalid_module',
        );
      }
    }
    final iconPath = manifest.basicInfo.iconPath;
    if (iconPath != null) {
      final bytes = contents.files[iconPath];
      if (bytes == null || bytes.isEmpty || bytes.length > pluginMaxIconBytes) {
        throw const PluginException(
          'The declared plugin icon is missing or exceeds 512 KiB.',
          code: 'invalid_icon',
        );
      }
      final extension = iconPath
          .substring(iconPath.lastIndexOf('.'))
          .toLowerCase();
      final isPng =
          bytes.length >= 8 &&
          pluginJsonEqual(bytes.sublist(0, 8), [
            137,
            80,
            78,
            71,
            13,
            10,
            26,
            10,
          ]);
      final isJpeg =
          bytes.length >= 3 &&
          pluginJsonEqual(bytes.sublist(0, 3), [255, 216, 255]);
      final signature = bytes.length >= 6
          ? String.fromCharCodes(bytes.take(6))
          : '';
      final isGif = signature == 'GIF87a' || signature == 'GIF89a';
      final isWebp =
          bytes.length >= 12 &&
          pluginJsonEqual(bytes.sublist(0, 4), [82, 73, 70, 70]) &&
          pluginJsonEqual(bytes.sublist(8, 12), [87, 69, 66, 80]);
      final valid = switch (extension) {
        '.png' => isPng,
        '.jpg' || '.jpeg' => isJpeg,
        '.gif' => isGif,
        '.webp' => isWebp,
        _ => false,
      };
      if (!valid) {
        throw const PluginException(
          'The declared plugin icon does not match its image format.',
          code: 'invalid_icon',
        );
      }
    }
    return manifest;
  }

  void _validateContributions(PluginManifest manifest) {
    for (final theme in manifest.themes) {
      PluginThemePreset.fromJson(theme);
    }
    for (final catalog in manifest.aiConfigs) {
      PluginAiCatalog.fromJson(catalog);
    }
    final iconIds = <String>{};
    for (final value in manifest.iconPacks) {
      if (!iconIds.add(PluginIconPack.fromJson(value).id)) {
        throw const FormatException('Duplicate icon pack ID.');
      }
    }
    final skillIds = <String>{};
    for (final value in manifest.skillPacks) {
      if (!skillIds.add(PluginSkillPack.fromJson(value).id)) {
        throw const FormatException('Duplicate skill pack ID.');
      }
    }
    final locales = <String>{};
    for (final value in manifest.languagePacks) {
      final pack = PluginLanguagePack.fromJson(value);
      if (!locales.add(pack.locale)) {
        throw const FormatException('Duplicate language pack locale.');
      }
    }
  }

  Future<void> _checkMetadata(
    PluginStoredRecord record,
    void Function() checkActive,
  ) => _logOperation(
    'validate',
    () => _validateMetadata(record, checkActive),
    pluginId: record.id,
  );

  Future<void> _validateMetadata(
    PluginStoredRecord record,
    void Function() checkActive,
  ) async {
    final manifest = _manifest(record);
    _validateContributions(manifest);
    _validateRequiredCapabilities(manifest, executable: true);
    if (!manifest.supportsAppVersion(appVersion)) {
      throw PluginException(
        'Plugin requires application version ${manifest.appVersion}.',
        code: 'app_incompatible',
      );
    }
    await _storage.validateVersion(record.version);
    checkActive();
    if (manifest.modulePath == null) return;
    if (!_runtimeAvailable) {
      throw const PluginException(
        'The WebAssembly runtime is unavailable.',
        code: 'runtime_unavailable',
      );
    }
    final module = await _modulePath(record, manifest, checkActive);
    final metadataRequest = _withHostLocale({
      'api_version': 1,
      'plugin_id': manifest.id,
    }, hostLocale)..['settings'] = _settingsValues(manifest, record.settings);
    final basic = await _invokeBounded(
      module,
      'Basic_info',
      metadataRequest,
      manifest.limits,
      PluginInvocationBudget(manifest.limits.timeMs),
      checkActive,
    );
    if (!pluginJsonEqual(
      PluginBasicInfo.fromJson(basic).toJson(),
      manifest.basicInfo.toJson(),
    )) {
      throw const PluginException(
        'Basic_info does not match the installed manifest.',
        code: 'metadata_mismatch',
        stage: 'metadata.Basic_info',
      );
    }
    if (manifest.nodes.isNotEmpty) {
      final response = await _invokeBounded(
        module,
        'Node_info',
        metadataRequest,
        manifest.limits,
        PluginInvocationBudget(manifest.limits.timeMs),
        checkActive,
      );
      if (response.length != 1 ||
          response['nodes'] is! List ||
          (response['nodes'] as List).length != manifest.nodes.length) {
        throw const PluginException(
          'Node_info must declare exactly the manifest nodes.',
          code: 'metadata_mismatch',
          stage: 'metadata.Node_info',
        );
      }
      final nodes = <String, Map<String, dynamic>>{};
      for (final raw in response['nodes'] as List) {
        if (raw is! Map<String, dynamic>) {
          throw const PluginException('Invalid Node_info response.');
        }
        final node = PluginNodeDefinition.fromJson(raw);
        if (nodes.containsKey(node.id)) {
          throw const PluginException('Duplicate Node_info node.');
        }
        nodes[node.id] = node.toJson();
      }
      if (!pluginJsonEqual(nodes, {
        for (final node in manifest.nodes) node.id: node.toJson(),
      })) {
        throw const PluginException(
          'Node_info does not match the installed manifest.',
          code: 'metadata_mismatch',
          stage: 'metadata.Node_info',
        );
      }
    }
    checkActive();
  }

  static Map<String, dynamic> _withHostLocale(
    Map<String, dynamic> request,
    PluginHostLocale locale,
  ) {
    final host = request['host'];
    if (host != null && host is! Map<String, dynamic>) {
      throw const PluginException('Plugin host context must be an object.');
    }
    return {
      ...request,
      'host': {
        if (host is Map<String, dynamic>) ...host,
        ...locale.toJson(),
        ...PluginHostCapabilities.toJson(),
      },
    };
  }

  Future<Map<String, dynamic>> _invokeBounded(
    String path,
    String entry,
    Map<String, dynamic> request,
    PluginLimits limits,
    PluginInvocationBudget budget,
    void Function() checkActive, {
    String? taskId,
  }) async {
    _checkJsonSize(request);
    final remaining = PluginLimits(
      memoryMb: limits.memoryMb,
      timeMs: budget.remainingMs,
      fuel: limits.fuel,
    );
    try {
      final Map<String, dynamic> response;
      final currentRuntime = runtime;
      if (currentRuntime is MeteredPluginRuntime) {
        final result = await budget.waitForGuest(
          () => currentRuntime.invokeMetered(
            path,
            entry,
            _copyJson(request),
            remaining,
            taskId: taskId,
          ),
          nativePluginTransportTimeout(remaining),
          checkActive,
        );
        response = result.response;
      } else {
        response = await budget.wait(
          runtime.invoke(path, entry, _copyJson(request), remaining),
          checkActive,
        );
      }
      _checkJsonSize(response);
      return _copyJson(response);
    } catch (error, stack) {
      Error.throwWithStackTrace(
        PluginException.fromError(error).atStage(entry),
        stack,
      );
    }
  }

  void _validateEditorResponse(
    PluginManifest manifest,
    Object? nodeId,
    Map<String, dynamic> response,
  ) {
    final fields = response['fields'];
    if (response.length != 1 || fields is! List || fields.length > 64) {
      throw const PluginException('Invalid Node_editor_add response.');
    }
    final declared = manifest.nodes
        .firstWhere((node) => node.id == nodeId)
        .fields;
    final parsed = fields.map((raw) {
      if (raw is! Map<String, dynamic>) {
        throw const PluginException('Invalid plugin editor field.');
      }
      return PluginFieldDefinition.fromJson(raw);
    }).toList();
    final expected = {for (final field in declared) field.key: field.toJson()};
    final actual = {for (final field in parsed) field.key: field.toJson()};
    if (actual.length != parsed.length || !pluginJsonEqual(expected, actual)) {
      throw const PluginException(
        'Plugin editor fields differ from the declared schema.',
        code: 'metadata_mismatch',
      );
    }
  }

  void _validateDependencies(
    String id,
    Map<String, PluginStoredRecord> records, {
    required bool requireVerified,
  }) {
    final visiting = <String>{};
    final visited = <String>{};
    void visit(String current) {
      if (visiting.contains(current)) {
        throw const PluginException(
          'Cyclic plugin dependencies.',
          code: 'dependency_cycle',
        );
      }
      if (visited.contains(current)) return;
      final record = records[current];
      if (record == null || !record.enabled) {
        throw PluginException(
          'Required plugin $current is missing or disabled.',
          code: 'dependency_missing',
        );
      }
      final manifest = _manifest(record);
      if (!manifest.supportsAppVersion(appVersion)) {
        throw PluginException(
          'Plugin $current is incompatible with this application.',
          code: 'app_incompatible',
        );
      }
      visiting.add(current);
      for (final dependency in manifest.dependencies) {
        final candidate = records[dependency.id];
        if (candidate == null ||
            !candidate.enabled ||
            (requireVerified && !_verified.contains(dependency.id))) {
          throw PluginException(
            'Required plugin ${dependency.id} is missing, disabled or unverified.',
            code: 'dependency_missing',
          );
        }
        if (!dependency.matches(_manifest(candidate).version)) {
          throw PluginException(
            'Plugin dependency ${dependency.id} requires ${dependency.version}.',
            code: 'dependency_version',
          );
        }
        visit(dependency.id);
      }
      visiting.remove(current);
      visited.add(current);
    }

    visit(id);
  }

  Set<String> _affected(String id) {
    final affected = <String>{id};
    var changed = true;
    while (changed) {
      changed = false;
      for (final record in _records.values) {
        if (!affected.contains(record.id) &&
            _manifest(record).dependencies
                .any((dependency) => affected.contains(dependency.id))) {
          affected.add(record.id);
          changed = true;
        }
      }
    }
    return affected;
  }

  void _disableDependents(
    Map<String, PluginStoredRecord> records,
    String id,
    String reason,
  ) {
    for (final affected in _affected(id)..remove(id)) {
      final record = records[affected];
      if (record != null) {
        records[affected] = _copy(
          record,
          enabled: false,
          clearGrants: true,
          lastError: reason,
        );
      }
    }
  }

  Map<String, (int, bool, String?)> _suspend(Iterable<String> ids) {
    final previous = <String, (int, bool, String?)>{};
    for (final id in ids.toList()) {
      final epoch = (_epochs[id] ?? 0) + 1;
      final version = _records[id]?.version.directoryName;
      // A later queued mutation must inherit the verification suspended by an
      // earlier one, while the epoch still cancels every older invocation.
      final wasVerified =
          _verified.remove(id) ||
          (version != null && _suspendedVerifiedVersions[id] == version);
      if (wasVerified && version != null) {
        _suspendedVerifiedVersions[id] = version;
      }
      previous[id] = (epoch, wasVerified, version);
      _epochs[id] = epoch;
      _cancelAnalyses(id);
    }
    return previous;
  }

  void _resume(Map<String, (int, bool, String?)> previous) {
    for (final entry in previous.entries) {
      if (_epochs[entry.key] != entry.value.$1) continue;
      _suspendedVerifiedVersions.remove(entry.key);
      if (entry.value.$2 &&
          _records[entry.key]?.version.directoryName == entry.value.$3 &&
          _records[entry.key]?.enabled == true) {
        _verified.add(entry.key);
      }
    }
    _publish();
  }

  Future<void> _commit(Map<String, PluginStoredRecord> next) async {
    await _storage.save(next.values);
    _records
      ..clear()
      ..addAll(next);
    _verified.removeWhere((id) => next[id]?.enabled != true);
    _suspendedVerifiedVersions.removeWhere(
      (id, version) =>
          next[id]?.enabled != true ||
          next[id]?.version.directoryName != version,
    );
    _publish();
  }

  void _publish() {
    _snapshot = List.unmodifiable(
      _records.values.map((record) {
        final manifest = _manifest(record);
        return InstalledPlugin(
          manifest: manifest,
          enabled: record.enabled,
          grantedPermissions: record.grantedPermissions,
          enabledNodeIds: _enabledNodes(
            record,
            manifest,
          ).map((node) => node.id).toSet(),
          hasRollback: record.previousVersion != null,
          lastError: record.lastError,
        );
      }),
    );
    final available = <PluginManifest>[];
    if (_featureEnabled && !_disposed) {
      for (final record in _records.values) {
        if (!record.enabled || !_verified.contains(record.id)) continue;
        try {
          _validateDependencies(record.id, _records, requireVerified: true);
          final manifest = _manifest(record);
          available.add(manifest.withNodes(_enabledNodes(record, manifest)));
        } catch (_) {
          /* unavailable dependency */
        }
      }
    }
    _catalog.replaceAll(available);
    if (!_disposed) notifyListeners();
  }

  Future<String> _modulePath(
    PluginStoredRecord record,
    PluginManifest manifest,
    void Function() checkActive,
  ) async {
    checkActive();
    final path = await _storage
        .modulePath(record.version, manifest.modulePath!)
        .timeout(
          nativePluginTransportTimeout(manifest.limits),
          onTimeout: () => throw const PluginException(
            'The plugin module path could not be prepared within the host limit.',
            code: 'host_timeout',
            stage: 'module.prepare',
          ),
        );
    checkActive();
    return path;
  }

  Future<T> _logOperation<T>(
    String stage,
    Future<T> Function() operation, {
    String? pluginId,
  }) async {
    final clock = Stopwatch()..start();
    try {
      final result = await operation();
      _emitLog(
        PluginLogEvent(
          stage: stage,
          pluginId:
              pluginId ??
              (result is InstalledPlugin ? result.manifest.id : null),
          success: true,
          elapsedMs: clock.elapsedMilliseconds,
        ),
      );
      return result;
    } catch (error, stack) {
      final failure = PluginException.fromError(error).atStage(stage);
      _emitLog(
        PluginLogEvent(
          stage: stage,
          pluginId: pluginId,
          success: false,
          elapsedMs: clock.elapsedMilliseconds,
          error: failure,
        ),
      );
      Error.throwWithStackTrace(failure, stack);
    }
  }

  void _emitLog(PluginLogEvent event) {
    try {
      onLog?.call(event);
    } catch (_) {
      // Observability must not change enablement, grants or cancellation.
    }
  }

  Future<T> _mutate<T>(Future<T> Function() body) {
    final completer = Completer<T>();
    _mutationTail = _mutationTail.then((_) async {
      try {
        if (_disposed) {
          throw const PluginException('Plugin manager is disposed.');
        }
        completer.complete(await body());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  PluginStoredRecord _record(String id) =>
      _records[id] ??
      (throw PluginException(
        'Plugin $id is not installed.',
        code: 'not_installed',
      ));
  PluginManifest _manifest(PluginStoredRecord record) =>
      PluginManifest.fromJson(record.version.manifest);
  List<PluginNodeDefinition> _enabledNodes(
    PluginStoredRecord record,
    PluginManifest manifest,
  ) => manifest.nodes
      .where((node) => !record.disabledNodeIds.contains(node.id))
      .toList(growable: false);

  PluginStoredRecord _copy(
    PluginStoredRecord record, {
    required bool enabled,
    Set<String>? grantedPermissions,
    Set<String>? disabledNodeIds,
    Map<String, dynamic>? settings,
    bool clearGrants = false,
    String? lastError,
  }) => PluginStoredRecord(
    version: record.version,
    previousVersion: record.previousVersion,
    enabled: enabled,
    grantedPermissions: clearGrants
        ? const {}
        : grantedPermissions ?? record.grantedPermissions,
    disabledNodeIds: disabledNodeIds ?? record.disabledNodeIds,
    settings: settings ?? record.settings,
    lastError: lastError,
  );
  static Map<String, dynamic> _settingsValues(
    PluginManifest manifest,
    Map<String, dynamic> values, {
    bool reconcile = false,
  }) {
    final definition = manifest.settings;
    final Map<String, dynamic> result;
    if (definition == null) {
      if (!reconcile && values.isNotEmpty) {
        throw const FormatException('This plugin declares no settings.');
      }
      result = {};
    } else {
      result = reconcile
          ? definition.reconcileValues(values)
          : definition.validateValues(values);
    }
    if (utf8.encode(jsonEncode(result)).length > pluginMaxSettingsBytes) {
      throw const PluginException(
        'Plugin settings exceed 64 KiB.',
        code: 'settings_size',
      );
    }
    return Map.unmodifiable(result);
  }

  void _validateRequiredCapabilities(
    PluginManifest manifest, {
    bool executable = false,
  }) {
    final missing = manifest.requiredCapabilities
        .where(
          (capability) =>
              !pluginSupportedCapabilities.contains(capability) ||
              (executable &&
                  capability == pluginMediaAnalysisCapability &&
                  _executionCapabilities.analysis == null),
        )
        .toList();
    if (missing.isNotEmpty) {
      throw PluginException(
        'Unsupported required capabilities: ${missing.join(', ')}',
        code: 'capability_unavailable',
      );
    }
  }

  void _requireInitialized() {
    if (!_initialized || _disposed) {
      throw const PluginException('Plugin manager is not initialized.');
    }
  }

  void _requireFeature() {
    if (!_featureEnabled || _disposed) {
      throw const PluginException(
        'Experimental plugins are disabled.',
        code: 'feature_disabled',
      );
    }
  }

  void _checkEpoch(String id, int epoch) {
    if ((_epochs[id] ?? 0) != epoch) {
      throw const PluginException(
        'Plugin invocation was cancelled.',
        code: 'cancelled',
      );
    }
  }

  void _checkFeatureRequest(int request) {
    _requireFeature();
    if (request != _featureRequest) {
      throw const PluginException(
        'Plugin activation was cancelled.',
        code: 'cancelled',
      );
    }
  }

  String _safeError(Object error) =>
      PluginException.fromError(error).diagnostic;
  static void _checkJsonSize(Map<String, dynamic> value) {
    if (utf8.encode(jsonEncode(value)).length > pluginMaxJsonBytes) {
      throw const PluginException(
        'Plugin request or response exceeds the JSON limit.',
        code: 'json_size',
      );
    }
  }

  static Map<String, dynamic> _copyJson(Map<String, dynamic> value) =>
      jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
  static Future<void> _bestEffort(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      /* Keep inert private files rather than undo a committed registry. */
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _featureEnabled = false;
    _suspend(_records.keys);
    _suspendedVerifiedVersions.clear();
    _catalog.clear();
    super.dispose();
  }
}
