import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'bounded_data.dart';
import 'coalescing_write_queue.dart';

/// 图编辑器的自动保存草稿服务。
///
/// 来源身份不依赖本次导入生成的 UUID，应用重启后重新导入相同来源仍可恢复。
/// 草稿不会覆盖正式版本，仅作为恢复兜底；保存和清除按同一个 key 的调用顺序执行。
class PipelineAutosave {
  PipelineAutosave._();

  static final String _sep = Platform.pathSeparator;
  static const _uuid = Uuid();
  static const _maxDraftBytes = 16 * 1024 * 1024;
  static final _writes = CoalescingWriteQueue();

  // Tests must await all operations before restoring these overrides.
  static Directory? directoryOverride;
  static Future<void> Function(File file, String contents)? writeOverride;

  /// 文件来源使用绝对、规范化 URI；没有来源路径的临时对象才使用导入 ID。
  static String keyForVideo(String path, {required String fallbackId}) =>
      jsonEncode([
        'video',
        if (path.isEmpty) ...[
          'id',
          fallbackId,
        ] else ...[
          'uri',
          File(path).absolute.uri.normalizePath().toString(),
        ],
      ]);

  /// 来源顺序属于容器流程的身份；结构化编码避免名称或分隔符产生歧义。
  static String keyForContainer(
    String name,
    Iterable<String> sourceIdentities,
  ) => jsonEncode(['container', name, sourceIdentities.toList()]);

  static Future<T> _serialize<T>(
    String key,
    Future<T> Function() operation, {
    bool coalesce = false,
  }) => _writes.enqueue(
    operation,
    // Reads and clearing must observe every save invoked before their barrier.
    key: coalesce ? '${directoryOverride?.path ?? ''}|$key' : null,
  );

  static Future<Directory> _draftDirectory() async =>
      directoryOverride ??
      Directory('${await _baseDir()}${_sep}pipeline_autosave');

  /// Android 无 HOME/APPDATA：使用持久、无需额外权限的应用支持目录。
  static Future<String> _baseDir() async {
    if (Platform.isAndroid) {
      final dir = await getApplicationSupportDirectory();
      return dir.path;
    }
    final home = Platform.environment['HOME'] ?? '/tmp';
    if (Platform.isWindows) {
      return '${Platform.environment['APPDATA'] ?? Directory.systemTemp.path}'
          '$_sep'
          'FFmpeg++';
    }
    if (Platform.isMacOS) {
      return '$home$_sep'
          'Library$_sep'
          'Application Support$_sep'
          'FFmpeg++';
    }
    final base =
        Platform.environment['XDG_DATA_HOME'] ??
        '$home$_sep'
            '.local$_sep'
            'share';
    return '$base$_sep'
        'FFmpeg++';
  }

  static File _draftFile(Directory directory, String key) {
    final digest = sha256.convert(utf8.encode(key));
    return File('${directory.path}${_sep}draft_$digest.json');
  }

  static File? _legacyDraftFile(Directory directory, String key) {
    final safe = key.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final filename = 'draft_$safe.json';
    // The old ASCII filename could never exist beyond the component limit.
    // Skip that fallback without hiding real read errors for bounded paths.
    if (filename.length > 255) return null;
    return File('${directory.path}$_sep$filename');
  }

  static Future<Map<String, dynamic>?> _readEnvelope(
    File file,
    String key,
  ) async {
    final List<int> bytes;
    try {
      bytes = await readBoundedBytes(file, maxBytes: _maxDraftBytes);
    } catch (error) {
      if (_isMissingFile(error)) return null;
      rethrow;
    }
    // Decode separately so malformed text is distinguishable from an I/O
    // failure. Loading reports both; clearing can preserve unowned bad text.
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Pipeline draft must contain an object');
    }
    if (decoded['key'] != key) return null;
    return decoded;
  }

  static bool _isMissingFile(Object error) =>
      error is FileSystemException && error.osError?.errorCode == 2;

  /// 在调用时冻结完整快照，写入完成前不会替换上一份有效草稿。
  /// 仅完整写入并原子替换后成功；失败抛出，且不阻断同 key 后续操作。
  static Future<void> save(String key, Map<String, dynamic> graphJson) {
    final String contents;
    try {
      contents = encodeBoundedJson({
        'key': key,
        'saved_at': DateTime.now().toIso8601String(),
        'graph': graphJson,
      }, maxBytes: _maxDraftBytes, indent: '  ');
    } catch (error, stack) {
      return Future<void>.error(error, stack);
    }
    return _serialize(key, () async {
      final directory = await _draftDirectory();
      await directory.create(recursive: true);
      final target = _draftFile(directory, key);
      final temporary = File(
        '${directory.path}$_sep.pipeline-draft-${_uuid.v4()}.tmp',
      );
      var created = false;
      try {
        await temporary.create(exclusive: true);
        created = true;
        final writer = writeOverride;
        if (writer != null) {
          await writer(temporary, contents);
        } else {
          await temporary.writeAsString(contents, flush: true);
        }
        if (await readBoundedText(temporary, maxBytes: _maxDraftBytes) != contents) {
          throw const FileSystemException('Incomplete pipeline draft write');
        }
        await temporary.rename(target.path);
      } finally {
        if (created) {
          try {
            if (await temporary.exists()) await temporary.delete();
          } catch (_) {}
        }
      }
    }, coalesce: true);
  }

  /// 仅读取原始 key 匹配的草稿；兼容旧版替换字符得到的文件名。
  /// 无匹配草稿返回 null；真实读取/解析失败抛出，允许调用方明确提示。
  static Future<Map<String, dynamic>?> load(String key) =>
      _serialize(key, () async {
        final directory = await _draftDirectory();
        final legacy = _legacyDraftFile(directory, key);
        Object? readError;
        StackTrace? readStack;
        for (final file in [
          _draftFile(directory, key),
          ?legacy,
        ]) {
          try {
            final envelope = await _readEnvelope(file, key);
            if (envelope == null) continue;
            final graph = envelope['graph'];
            if (graph is! Map<String, dynamic>) {
              throw const FormatException(
                'Pipeline draft graph must be an object',
              );
            }
            return graph;
          } catch (error, stack) {
            readError ??= error;
            readStack ??= stack;
          }
        }
        if (readError != null) Error.throwWithStackTrace(readError, readStack!);
        return null;
      });

  /// 清除新旧草稿；旧文件只有原始 key 匹配时才删除，避免删除碰撞项目的草稿。
  /// 无法解析或确认归属的旧文件保留并跳过；真实读取/删除失败仍抛出。
  static Future<void> clear(String key) => _serialize(key, () async {
    final directory = await _draftDirectory();
    final target = _draftFile(directory, key);
    try {
      await target.delete();
    } catch (error) {
      if (!_isMissingFile(error)) rethrow;
    }
    final legacy = _legacyDraftFile(directory, key);
    if (legacy == null) return;
    final Map<String, dynamic>? envelope;
    try {
      envelope = await _readEnvelope(legacy, key);
    } on FormatException {
      // An old filename may collide with another key. Corrupt contents cannot
      // establish ownership, so preserve that file without blocking cleanup.
      return;
    }
    if (envelope != null) await legacy.delete();
  });
}
