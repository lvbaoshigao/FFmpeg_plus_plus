import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'ai_credential_store.dart';
import 'bounded_data.dart';
import 'coalescing_write_queue.dart';
import 'diagnostic_trace.dart';

final _s = Platform.pathSeparator;

/// A failed read never represents an empty library. Partial reads retain every
/// unsupported record for subsequent saves, even when callers cannot display it.
enum LibraryLoadState { notLoaded, missing, loaded, partiallyLoaded, failed }

/// Best-effort detection against the last known snapshot, not a cross-process
/// atomic compare-and-swap: independent processes can still race after the read.
class LibraryConflictException implements Exception {
  const LibraryConflictException();

  @override
  String toString() =>
      'Config library changed since it was loaded; reload before saving.';
}

class _LibrarySnapshot {
  _LibrarySnapshot(this.contents, this.records, this.quarantinedIndices);

  final String? contents;
  final List<dynamic> records;
  final Set<int> quarantinedIndices;

  List<Map<String, dynamic>> get entries => [
    for (var index = 0; index < records.length; index++)
      if (!quarantinedIndices.contains(index))
        records[index] as Map<String, dynamic>,
  ];
}

class ConfigService {
  ConfigService({
    AiCredentialStore? credentialStore,
    this._trace,
    Future<Directory> Function()? supportDirectory,
  }) : _credentialStore = credentialStore ?? AiCredentialStore(),
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  final AiCredentialStore _credentialStore;
  final DiagnosticTrace? _trace;
  final Future<Directory> Function() _supportDirectory;

  AppConfig? _pendingMigration;
  bool _settingsLoadFailed = false;

  String? _persistenceError;

  static const _maxSettingsBytes = 4 * 1024 * 1024;
  static const _maxLibraryBytes = 16 * 1024 * 1024;
  static const _maxTaskHistoryBytes = 16 * 1024 * 1024;
  static const _filename = 'settings.json';
  static const _libraryFilename = 'config_library.json';
  static const _taskHistoryFilename = 'task_history.json';

  /// 连续修改（拖动滑块、输入框逐字输入）时的落盘防抖间隔。
  static const _saveDebounce = Duration(milliseconds: 400);

  AppConfig _config = AppConfig();
  AppConfig get config => _config;

  /// Non-null only when the most recent settings persistence attempt failed.
  String? get persistenceError => _persistenceError;

  Timer? _saveTimer;
  Future<void>? _saveInFlight;
  // Loads, writes and recovery share one queue so a failed read cannot race a
  // pending whole-library replacement. Its tail always succeeds; callers still
  // receive the error from their own operation.
  Future<void> _librarySave = Future<void>.value();
  LibraryLoadState _libraryLoadState = LibraryLoadState.notLoaded;
  Object? _libraryLoadError;
  _LibrarySnapshot? _librarySnapshot;
  String? _libraryPath;
  File? _libraryRecoveryBackup;

  LibraryLoadState get libraryLoadState => _libraryLoadState;
  Object? get libraryLoadError => _libraryLoadError;
  int get quarantinedLibraryEntryCount =>
      _librarySnapshot?.quarantinedIndices.length ?? 0;

  /// Also available if recovery backed up the source but replacement failed.
  File? get libraryRecoveryBackup => _libraryRecoveryBackup;
  final _taskHistoryWrites = CoalescingWriteQueue();
  bool _taskHistoryLoadFailed = false;
  bool _dirty = false;

  /// 每次 [update] 自增，用于判断“本次写盘完成时是否又有新改动”，
  /// 避免旧写盘把新改动误标成已保存。
  int _editGeneration = 0;

  Future<void> load() async {
    var span = _trace?.begin('storage.settings_load');
    var fileExists = false;
    Map<String, dynamic> json = {};
    _settingsLoadFailed = true;
    _pendingMigration = null;
    try {
      final dir = await _configDir();
      final file = File('$dir$_s$_filename');
      fileExists = await file.exists();
      if (fileExists) {
        final decoded = jsonDecode(await readBoundedText(file, maxBytes: _maxSettingsBytes));
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException(
            'Settings file must contain a JSON object.',
          );
        }
        json = decoded;
      }
      _config = AppConfig.fromJson(json);
      _settingsLoadFailed = false;
      _persistenceError = null;
    } catch (error) {
      _persistenceError =
          'Settings could not be loaded; original file preserved.';
      debugPrint('[ConfigService] $_persistenceError');
      _config = AppConfig();
      span?.finish(
        success: false,
        error: error,
        details: {'reason': 'load_failed', 'responseFields': json.length},
      );
      return;
    }

    // The persisted setting controls diagnostics too. Do not activate it until
    // the settings object has been parsed and accepted.
    if (span != null && !_config.veryVerboseLogs) {
      span.finish(
        success: true,
        details: {
          'reason': fileExists ? 'loaded' : 'missing',
          'responseFields': json.length,
        },
      );
      span = null;
    }
    _trace?.setEnabled(_config.veryVerboseLogs);
    span ??= _trace?.begin(
      'storage.settings_load',
      details: {'reason': fileExists ? 'loaded' : 'missing'},
    );

    try {
      if (!json.containsKey('use_dynamic_color') && Platform.isAndroid) {
        _config.useDynamicColor = true;
      }
      final restoreSpan = _trace?.begin(
        'storage.credential_restore',
        details: {'profileCount': _config.aiProfiles.length},
      );
      try {
        await _credentialStore.restore(_config);
        restoreSpan?.finish(success: true);
      } catch (error) {
        restoreSpan?.finish(success: false, error: error);
        rethrow;
      }

      final hasLegacyKeys = _containsLegacyAiKeys(json);
      var migrationFailed = false;
      if (hasLegacyKeys) {
        final migrationSpan = _trace?.begin(
          'storage.settings_migration',
          details: {'reason': 'legacy_keys'},
        );
        // Keep a separate snapshot: later UI edits must not discard a credential
        // whose only persisted copy is still in the legacy settings file.
        _pendingMigration = _snapshot(_config);
        try {
          await save();
          migrationFailed = _persistenceError != null;
          migrationSpan?.finish(
            success: !migrationFailed,
            details: {
              'reason': migrationFailed ? 'migration_failed' : 'migrated',
            },
          );
        } catch (error) {
          migrationSpan?.finish(
            success: false,
            error: error,
            details: {'reason': 'migration_failed'},
          );
          rethrow;
        }
      }
      span?.finish(
        success: !migrationFailed,
        details: {
          'reason': migrationFailed
              ? 'migration_failed'
              : (fileExists ? 'loaded' : 'missing'),
          'responseFields': json.length,
          'migrated': hasLegacyKeys && !migrationFailed,
        },
      );
    } catch (error) {
      span?.finish(success: false, error: error);
      rethrow;
    }
  }

  Future<void> save() async {
    final span = _trace?.begin('storage.settings_save');
    var completed = false;
    var reason = 'saved';
    Object? thrownError;
    _saveTimer?.cancel();
    _saveTimer = null;
    _dirty = true;
    // 串行化写入，避免两次保存交错写同一个文件产生半截 JSON
    final prev = _saveInFlight;
    final next = () async {
      if (prev != null) {
        // 上一次写盘失败不能让后续所有写盘都失败：这里只记录，继续本次写。
        // （原实现直接 await，一次失败即永久断掉写盘链。）
        try {
          await prev;
        } catch (error, stack) {
          debugPrint('[ConfigService] previous save failed: $error\n$stack');
        }
      }
      // The preceding queued save may have cleared the shared dirty flag.
      _dirty = true;
      if (_settingsLoadFailed) {
        _persistenceError =
            'Settings could not be loaded; original file preserved.';
        debugPrint('[ConfigService] $_persistenceError');
        reason = 'settings_load_failed';
        return;
      }
      final generation = _editGeneration;
      final snapshot = _snapshot(_config);
      final migration = _pendingMigration;
      if (migration != null) {
        if (!await _credentialStore.save(migration, migrationOnly: true)) {
          _persistenceError =
              'Credentials were not saved; settings file preserved.';
          debugPrint('[ConfigService] $_persistenceError');
          reason = 'migration_failed';
          return;
        }
        // Never replay an older credential after its migration succeeded.
        _pendingMigration = null;
      }
      if (!await _credentialStore.save(snapshot)) {
        _persistenceError =
            'Credentials were not saved; settings file preserved.';
        debugPrint('[ConfigService] $_persistenceError');
        reason = 'credential_save_failed';
        return;
      }
      final dir = await _configDir();
      final file = File('$dir$_s$_filename');
      await _replaceFile(
        file,
        encodeBoundedJson(snapshot.toJson(), maxBytes: _maxSettingsBytes, indent: '  '),
      );
      _persistenceError = null;
      // 只有真正写成功、且期间没有新的修改，才清除脏标记。
      if (generation == _editGeneration) {
        _dirty = false;
      }
    }();
    _saveInFlight = next;
    try {
      await next;
      completed = true;
    } catch (error) {
      thrownError = error;
      reason = 'write_failed';
      _persistenceError =
          'Settings could not be saved; previous file preserved.';
      rethrow;
    } finally {
      span?.finish(
        success: completed && _persistenceError == null,
        error: thrownError,
        details: {'reason': reason},
      );
      // 按引用清空，避免把后来者的 in-flight 引用抹掉。
      if (identical(_saveInFlight, next)) {
        _saveInFlight = null;
      }
    }
  }

  // Detach nested settings without decoding credentials a second time.
  AppConfig _snapshot(AppConfig source) {
    final copy = AppConfig.fromJson(
      jsonDecode(encodeBoundedJson(source.toJson(), maxBytes: _maxSettingsBytes)) as Map<String, dynamic>,
    );
    copy.aiApiKey = source.aiApiKey;
    for (var index = 0; index < source.aiProfiles.length; index++) {
      copy.aiProfiles[index]
        ..apiKey = source.aiProfiles[index].apiKey
        ..apiKeys = List<String>.of(source.aiProfiles[index].apiKeys);
    }
    return copy;
  }

  /// 修改配置。落盘是防抖的：滑块拖动等高频调用只会在停止后写一次磁盘，
  /// 内存中的 [config] 立即生效。需要立刻持久化时调用 [flush]。
  Future<void> update(AppConfig Function(AppConfig) transform) async {
    _config = transform(_config);
    _dirty = true;
    _editGeneration++;
    _saveTimer?.cancel();
    _saveTimer = Timer(_saveDebounce, () {
      if (_dirty) {
        // Timer callbacks have no awaiting caller. Preserve dirty/error state
        // for flush/retry without promoting an ordinary I/O failure to a crash.
        unawaited(
          save().catchError((Object error) {
            debugPrint(
              '[ConfigService] Settings save failed (${error.runtimeType}).',
            );
          }),
        );
      }
    });
  }

  /// 立即写入尚未落盘的修改（退出应用前调用）。
  Future<void> flush() async {
    if (_dirty) {
      await save();
    } else {
      final inFlight = _saveInFlight;
      if (inFlight != null) {
        try {
          await inFlight;
        } catch (_) {}
      }
    }
  }

  void dispose() {
    _saveTimer?.cancel();
    _saveTimer = null;
    // [FIX L-6] 退出时确保最后一次落盘不被取消：若仍有未落盘的修改（防抖尚未
    // 触发的 save），先触发一次 save() 产生写盘 Future；再保留正在进行的写盘
    // Future（不主动取消），并在协程中吞掉异常。dispose 是同步的，无法 await。
    if (_dirty) {
      _saveInFlight = save(); // save() 内部会串行等待前一次写盘
    }
    final inFlight = _saveInFlight;
    if (inFlight != null) {
      unawaited(inFlight.catchError((_) {}));
    }
    _saveInFlight = null;
  }

  // Write beside the target, then replace it only after a complete flushed write.
  // An interrupted write must leave the last readable settings/library/history.
  static Future<void> _replaceFile(File target, String contents) async {
    final staging = await target.parent.createTemp('.config-write-');
    final temporary = File('${staging.path}${_s}payload.tmp');
    try {
      await temporary.writeAsString(contents, flush: true);
      await temporary.rename(target.path);
    } finally {
      try {
        await staging.delete(recursive: true);
      } catch (_) {}
    }
  }

  // --- Config Library persistence ---

  Future<T> _serializeLibrary<T>(Future<T> Function() operation) {
    final result = _librarySave.then((_) => operation());
    _librarySave = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  static bool _isMissingFile(Object error) =>
      error is FileSystemException && error.osError?.errorCode == 2;

  static bool _isSupportedLibraryEntry(Map<String, dynamic> entry) {
    try {
      // Match the document reader's basic types without requiring a runnable
      // graph, installed plugins, or a particular export format.
      for (final key in ['id', 'name', 'description', 'updated_at', 'format']) {
        if (entry[key] != null && entry[key] is! String) return false;
      }
      if (entry['graph'] != null) {
        if (entry['graph'] is! Map<String, dynamic>) return false;
        PipelineGraph.fromJson(entry['graph'] as Map<String, dynamic>);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  static _LibrarySnapshot _parseLibrary(String? contents) {
    if (contents == null) return _LibrarySnapshot(null, [], {});
    final decoded = jsonDecode(contents);
    if (decoded is! List<dynamic>) {
      throw const FormatException('Config library must contain a JSON list.');
    }
    final quarantined = <int>{};
    for (var index = 0; index < decoded.length; index++) {
      final entry = decoded[index];
      if (entry is! Map<String, dynamic> || !_isSupportedLibraryEntry(entry)) {
        quarantined.add(index);
      }
    }
    return _LibrarySnapshot(contents, decoded, quarantined);
  }

  static Future<_LibrarySnapshot> _readLibrary(File file) async {
    String? contents;
    try {
      // File.exists() can hide access errors as a missing file. Only an actual
      // ENOENT read is an empty library; directories and denied reads fail.
      contents = await readBoundedText(file, maxBytes: _maxLibraryBytes);
    } catch (error) {
      if (!_isMissingFile(error)) rethrow;
    }
    return _parseLibrary(contents);
  }

  void _acceptLibrary(String path, _LibrarySnapshot snapshot) {
    _libraryPath = path;
    _librarySnapshot = snapshot;
    _libraryLoadError = null;
    _libraryLoadState = snapshot.contents == null
        ? LibraryLoadState.missing
        : snapshot.quarantinedIndices.isEmpty
        ? LibraryLoadState.loaded
        : LibraryLoadState.partiallyLoaded;
  }

  void _failLibraryRead(Object error) {
    _libraryLoadState = LibraryLoadState.failed;
    _libraryLoadError = error;
  }

  /// Returns supported records and keeps unsupported records in isolation.
  /// I/O and whole-file parse failures throw and block saveLibrary until an
  /// explicit successful load or recoverLibrary. The original is never changed.
  Future<List<Map<String, dynamic>>> loadLibrary() =>
      _loadLibrary(strict: false);

  /// Like loadLibrary, but rejects even a partial library. The partial snapshot
  /// remains isolated and ordinary saves still preserve its unsupported records.
  Future<List<Map<String, dynamic>>> loadLibraryStrict() =>
      _loadLibrary(strict: true);

  Future<List<Map<String, dynamic>>> _loadLibrary({
    required bool strict,
  }) async {
    final span = _trace?.begin('storage.library_load');
    try {
      final entries = await _serializeLibrary(() async {
        final File file;
        final _LibrarySnapshot snapshot;
        try {
          final dir = await _configDir();
          file = File('$dir$_s$_libraryFilename');
          snapshot = await _readLibrary(file);
        } catch (error) {
          _failLibraryRead(error);
          rethrow;
        }
        _acceptLibrary(file.path, snapshot);
        if (strict && snapshot.quarantinedIndices.isNotEmpty) {
          throw const FormatException(
            'Config library contains isolated unsupported entries.',
          );
        }
        return snapshot.entries;
      });
      span?.finish(
        success: true,
        details: {
          'reason': _libraryLoadState.name,
          'itemCount': entries.length,
          'skippedCount': quarantinedLibraryEntryCount,
        },
      );
      return entries;
    } catch (error) {
      span?.finish(
        success: false,
        error: error,
        details: {'reason': 'read_failed'},
      );
      rethrow;
    }
  }

  static _LibrarySnapshot _freezeLibrary(List<Map<String, dynamic>> entries) {
    final snapshot = _parseLibrary(
      encodeBoundedJson(entries, maxBytes: _maxLibraryBytes, indent: '  '),
    );
    if (snapshot.quarantinedIndices.isNotEmpty) {
      throw const FormatException('Cannot save an unsupported config entry.');
    }
    return snapshot;
  }

  /// Completes only after atomic replacement. Encoding, read and write failures
  /// throw. Each invocation freezes its payload before joining the shared queue.
  /// Isolated on-disk records are merged into that payload, including bad maps.
  Future<void> saveLibrary(List<Map<String, dynamic>> entries) async {
    final span = _trace?.begin(
      'storage.library_save',
      details: {'itemCount': entries.length},
    );
    try {
      final frozen = _freezeLibrary(entries);
      await _serializeLibrary(() async {
        if (_libraryLoadState == LibraryLoadState.failed) {
          throw StateError(
            'Config library read failed; reload or recoverLibrary before saving.',
          );
        }
        final dir = await _configDir();
        final file = File('$dir$_s$_libraryFilename');
        final _LibrarySnapshot current;
        try {
          current = await _readLibrary(file);
        } catch (error) {
          _failLibraryRead(error);
          rethrow;
        }
        final previous = _librarySnapshot;
        if (_libraryPath == file.path &&
            previous != null &&
            previous.contents != current.contents) {
          throw const LibraryConflictException();
        }
        final combined = List<dynamic>.of(frozen.records);
        for (final index in current.quarantinedIndices) {
          combined.insert(
            index < combined.length ? index : combined.length,
            current.records[index],
          );
        }
        final contents = encodeBoundedJson(combined, maxBytes: _maxLibraryBytes, indent: '  ');
        await _replaceFile(file, contents);
        _acceptLibrary(file.path, _parseLibrary(contents));
      });
      span?.finish(success: true, details: {'itemCount': entries.length});
    } catch (error) {
      span?.finish(
        success: false,
        error: error,
        details: {'reason': 'write_failed', 'itemCount': entries.length},
      );
      rethrow;
    }
  }

  /// Explicitly replaces an unreadable/partial library after preserving its
  /// exact original bytes in a unique recovery directory. A backup failure
  /// prevents replacement. A replacement failure preserves the backup and the
  /// source, keeps saving blocked, and can be retried.
  /// Returns the backup file, or null when the original did not exist.
  Future<File?> recoverLibrary(List<Map<String, dynamic>> entries) async {
    final frozen = _freezeLibrary(entries);
    return _serializeLibrary(() async {
      try {
        final dir = await _configDir();
        final file = File('$dir$_s$_libraryFilename');
        Digest? originalDigest;
        try {
          originalDigest = await sha256.bind(file.openRead()).first;
        } catch (error) {
          if (!_isMissingFile(error)) rethrow;
        }
        File? backup;
        if (originalDigest != null) {
          final backupDir = await file.parent.createTemp('.library-recovery-');
          backup = File('${backupDir.path}${_s}config_library.json');
          try {
            await file.copy(backup.path);
            if (await sha256.bind(backup.openRead()).first != originalDigest) {
              throw const FileSystemException(
                'Incomplete library recovery backup',
              );
            }
          } catch (_) {
            // Only an incomplete backup is disposable. A complete backup must
            // survive a later replacement failure.
            try {
              await backupDir.delete(recursive: true);
            } catch (_) {}
            rethrow;
          }
          _libraryRecoveryBackup = backup;
        }
        await _replaceFile(file, frozen.contents!);
        _acceptLibrary(file.path, frozen);
        _libraryRecoveryBackup = backup;
        return backup;
      } catch (error) {
        _failLibraryRead(error);
        rethrow;
      }
    });
  }

  // --- 处理队列结果持久化 ---
  // 队列（含已完成/失败/等待中的任务结果）落盘到 task_history.json，
  // 下次启动恢复展示；仅结构性变化（增删/状态终态）时写入，进度心跳不落盘。

  Future<List<Map<String, dynamic>>> loadTaskHistory() async {
    final span = _trace?.begin('storage.task_history_load');
    _taskHistoryLoadFailed = true;
    try {
      final dir = await _configDir();
      final file = File('$dir$_s$_taskHistoryFilename');
      if (!await file.exists()) {
        _taskHistoryLoadFailed = false;
        span?.finish(
          success: true,
          details: {'reason': 'missing', 'itemCount': 0, 'skippedCount': 0},
        );
        return [];
      }
      final list = jsonDecode(await readBoundedText(file, maxBytes: _maxTaskHistoryBytes)) as List<dynamic>;
      _taskHistoryLoadFailed = false;
      final entries = <Map<String, dynamic>>[];
      var skippedCount = 0;
      for (final entry in list) {
        if (entry is Map<String, dynamic>) {
          entries.add(entry);
        } else {
          skippedCount++;
        }
      }
      span?.finish(
        success: true,
        details: {
          'itemCount': entries.length,
          'skippedCount': skippedCount,
          'totalCount': list.length,
        },
      );
      return entries;
    } catch (error) {
      span?.finish(
        success: false,
        error: error,
        details: {'reason': 'read_failed'},
      );
      return [];
    }
  }

  Future<void> saveTaskHistory(List<Map<String, dynamic>> entries) {
    // A rejected disk snapshot must never be mistaken for an empty history.
    if (_taskHistoryLoadFailed) return Future<void>.value();
    final itemCount = entries.length;
    final span = _trace?.begin(
      'storage.task_history_save',
      details: {'itemCount': itemCount},
    );
    try {
      // Keep caller graphs out of suspended async contexts. Only the current
      // write and latest waiting encoded snapshot may retain their contents.
      final contents = encodeBoundedJson(entries, maxBytes: _maxTaskHistoryBytes);
      return _finishTaskHistoryWrite(_enqueueTaskHistory(contents), span, itemCount);
    } catch (error) {
      span?.finish(success: false, error: error,
        details: {'reason': 'write_failed', 'itemCount': itemCount});
      return Future<void>.value();
    }
  }

  Future<void> _enqueueTaskHistory(String contents) =>
      _taskHistoryWrites.enqueue(() async {
        final dir = await _configDir();
        await _replaceFile(File('$dir$_s$_taskHistoryFilename'), contents);
      }, key: _taskHistoryFilename);

  Future<void> _finishTaskHistoryWrite(
    Future<void> write, DiagnosticSpan? span, int itemCount,
  ) async {
    try {
      await write;
      span?.finish(success: true, details: {'itemCount': itemCount});
    } catch (error) {
      span?.finish(success: false, error: error,
        details: {'reason': 'write_failed', 'itemCount': itemCount});
    }
  }

  Future<String> _configDir() async {
    final appDir = await _supportDirectory();
    final dir = Directory('${appDir.path}${_s}ffmpegpp_gui');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir.path;
  }

  bool _containsLegacyAiKeys(Map<String, dynamic> json) {
    if ((json['ai_api_key'] as String? ?? '').isNotEmpty) return true;
    final profiles = json['ai_profiles'];
    if (profiles is! List) return false;
    return profiles.whereType<Map>().any(
      (profile) =>
          (profile['api_key'] as String? ?? '').isNotEmpty ||
          (profile['api_keys'] as List?)?.isNotEmpty == true,
    );
  }
}
