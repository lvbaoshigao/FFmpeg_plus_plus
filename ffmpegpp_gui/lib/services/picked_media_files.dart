import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:uuid/uuid.dart';

/// Readable media paths prepared from native picker results.
///
/// File URIs keep the selected original. SAF and other provider URIs are copied
/// with back-pressure, without loading the whole media file into the Dart heap.
class PickedMediaFiles {
  PickedMediaFiles._();

  final paths = <String>[];
  final failures = <({String name, Object error})>[];
  final _copies = <File>[];

  static Future<PickedMediaFiles> prepare(List<PlatformFile> files) async {
    final result = PickedMediaFiles._();
    for (final picked in files) {
      final path = picked.path;
      if (path != null) {
        result.paths.add(path);
        continue;
      }

      // Provider names are labels, not paths. Each selection owns its own copy.
      final name = picked.name.replaceAll(RegExp(r'[\\/]'), '_');
      final dot = name.lastIndexOf('.');
      final extension = dot > 0 && name.length - dot <= 17
          ? name.substring(dot)
          : '';
      final stem = extension.isEmpty ? name : name.substring(0, dot);
      // Bound UTF-8 length even for four-byte characters, leaving room for the
      // unique suffix and a real media extension under common 255-byte limits.
      final shortStem = String.fromCharCodes(stem.runes.take(24));
      final destination = File(
        '${Directory.systemTemp.path}/ffmpegpp_import_${shortStem}_${const Uuid().v4()}$extension',
      );
      try {
        final sink = destination.openWrite();
        try {
          await sink.addStream(picked.readAsByteStream());
        } catch (error, stack) {
          try {
            await sink.close();
          } catch (_) {
            // Closing an already failed sink must preserve the read failure.
          }
          Error.throwWithStackTrace(error, stack);
        }
        await sink.close();
        result._copies.add(destination);
        result.paths.add(destination.path);
      } catch (error) {
        await _deleteCopy(destination);
        result.failures.add((name: picked.name, error: error));
      }
    }
    return result;
  }

  /// Discards only copies this selection created when its destination expires.
  Future<void> discardCopies() async {
    for (final file in _copies) {
      await _deleteCopy(file);
    }
    _copies.clear();
  }

  static Future<void> _deleteCopy(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // Cleanup may retry later; never delete a user-selected original.
    }
  }
}
