import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// 图编辑器的自动保存草稿服务。
///
/// 来源身份不依赖本次导入生成的 UUID，应用重启后重新导入相同来源仍可恢复。
/// 草稿不会覆盖正式版本，仅作为恢复兜底；保存和清除按同一个 key 的调用顺序执行。
class PipelineAutosave {
  PipelineAutosave._();

  static final String _sep = Platform.pathSeparator;
  static const _uuid = Uuid();
  static final _pending = <String, Future<void>>{};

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

  static Future<T> _serialize<T>(String key, Future<T> Function() operation) {
    final previous = _pending[key] ?? Future<void>.value();
    final result = previous.then((_) => operation());
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _pending[key] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_pending[key], tail)) _pending.remove(key);
      }),
    );
    return result;
  }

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

  static File _legacyDraftFile(Directory directory, String key) {
    final safe = key.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return File('${directory.path}${_sep}draft_$safe.json');
  }

  static Future<Map<String, dynamic>?> _readEnvelope(
    File file,
    String key,
  ) async {
    try {
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic> || decoded['key'] != key) {
        return null;
      }
      return decoded;
    } catch (_) {
      return null;
    }
  }

  /// 在调用时冻结完整快照，写入完成前不会替换上一份有效草稿。
  /// 草稿只是兜底，失败不打断编辑，也不阻断同 key 的后续操作。
  static Future<void> save(String key, Map<String, dynamic> graphJson) {
    final String contents;
    try {
      contents = const JsonEncoder.withIndent('  ').convert({
        'key': key,
        'saved_at': DateTime.now().toIso8601String(),
        'graph': graphJson,
      });
    } catch (_) {
      return Future<void>.value();
    }
    return _serialize(key, () async {
      try {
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
          if (await temporary.readAsString() != contents) {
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
      } catch (_) {}
    });
  }

  /// 仅读取原始 key 匹配的草稿；兼容旧版替换字符得到的文件名。
  static Future<Map<String, dynamic>?> load(String key) =>
      _serialize(key, () async {
        try {
          final directory = await _draftDirectory();
          for (final file in [
            _draftFile(directory, key),
            _legacyDraftFile(directory, key),
          ]) {
            final envelope = await _readEnvelope(file, key);
            final graph = envelope?['graph'];
            if (graph is Map<String, dynamic>) return graph;
          }
        } catch (_) {}
        return null;
      });

  /// 清除新旧草稿；旧文件只有原始 key 匹配时才删除，避免删除碰撞项目的草稿。
  static Future<void> clear(String key) => _serialize(key, () async {
    try {
      final directory = await _draftDirectory();
      final target = _draftFile(directory, key);
      try {
        if (await target.exists()) await target.delete();
      } catch (_) {}
      final legacy = _legacyDraftFile(directory, key);
      if (await _readEnvelope(legacy, key) != null) {
        try {
          await legacy.delete();
        } catch (_) {}
      }
    } catch (_) {}
  });
}
