import 'dart:io';

import 'package:file_picker/file_picker.dart';

const int maxFppxImportBytes = 128 * 1024 * 1024;

/// Runs an import with a path-backed copy when the picker only exposes a URI.
///
/// Existing local paths are passed through unchanged and remain caller-owned.
/// A URI-only selection is streamed into an owned temporary .fppx file, which
/// remains available until [action] completes and is then removed.
Future<T> withStagedFppxFile<T>(
  PlatformFile picked,
  Future<T> Function(String path) action, {
  Directory? tempDirectory,
  int maxBytes = maxFppxImportBytes,
}) async {
  if (maxBytes < 0) {
    throw ArgumentError.value(maxBytes, 'maxBytes', 'Must be non-negative.');
  }

  final sourcePath = picked.path;
  if (sourcePath != null &&
      sourcePath.trim().isNotEmpty &&
      !_isContentUri(sourcePath)) {
    return action(sourcePath);
  }

  final reportedLength = picked.lengthSync();
  if (reportedLength != null && reportedLength > maxBytes) {
    throw FormatException('FPPX import exceeds the $maxBytes-byte limit.');
  }

  final stagingDirectory = await (tempDirectory ?? Directory.systemTemp)
      .createTemp('ffmpegpp-fppx-');
  final stagedFile = File(
    '${stagingDirectory.path}${Platform.pathSeparator}selected.fppx',
  );
  IOSink? sink;
  try {
    sink = stagedFile.openWrite();
    var byteCount = 0;
    await for (final chunk in picked.readAsByteStream()) {
      byteCount += chunk.length;
      if (byteCount > maxBytes) {
        throw FormatException('FPPX import exceeds the $maxBytes-byte limit.');
      }
      sink.add(chunk);
    }
    await sink.flush();
    await sink.close();
    sink = null;
    return await action(stagedFile.path);
  } finally {
    if (sink != null) {
      try {
        await sink.close();
      } catch (_) {
        // A failed stream may also make closing its partial sink fail.
      }
    }
    try {
      if (await stagingDirectory.exists()) {
        await stagingDirectory.delete(recursive: true);
      }
    } catch (_) {
      // Cleanup is scoped to the unique directory created above.
    }
  }
}

bool isFppxFileName(String name) => name.toLowerCase().endsWith('.fppx');

bool _isContentUri(String path) =>
    Uri.tryParse(path)?.scheme.toLowerCase() == 'content';
