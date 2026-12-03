import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'wallpaper/wallpaper_import.dart';

/// A file image that decodes only its first frame, including for animated files.
///
/// [FileImage]'s runtime-type equality keeps static and animated cache entries
/// separate. The supplied decoder still applies an outer [ResizeImage]'s sizing.
class StaticFileImage extends FileImage {
  const StaticFileImage(super.file, {super.scale});

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) =>
      _load(key, decode);

  @override
  // Retain FileImage's legacy entry point for callers using loadBuffer.
  ImageStreamCompleter loadBuffer(
    FileImage key,
    // ignore: deprecated_member_use
    DecoderBufferCallback decode,
  ) => _load(key, decode);

  ImageStreamCompleter _load(
    FileImage key,
    Future<ui.Codec> Function(ui.ImmutableBuffer buffer) decode,
  ) {
    final image = _loadFirstFrame(key, decode);
    final completer = OneFrameImageStreamCompleter(
      image,
      informationCollector: () => [ErrorDescription('Path: ${file.path}')],
    )..debugLabel = key.file.path;
    // Eviction can remove every listener while the first frame is still loading.
    // Keep the completer alive until it receives that frame, so a discarded
    // decode releases its image instead of delivering it to a disposed stream.
    final pendingHandle = completer.keepAlive();
    unawaited(
      image.then<void>(
        (_) => pendingHandle.dispose(),
        onError: (Object _, StackTrace _) => pendingHandle.dispose(),
      ),
    );
    return completer;
  }

  Future<ImageInfo> _loadFirstFrame(
    FileImage key,
    Future<ui.Codec> Function(ui.ImmutableBuffer buffer) decode,
  ) async {
    // Mirror FileImage's empty-file eviction and File test-double support.
    if (await key.file.length() == 0) {
      PaintingBinding.instance.imageCache.evict(key);
      throw StateError(
        '${key.file} is empty and cannot be loaded as an image.',
      );
    }
    final buffer = key.file.runtimeType == File
        ? await ui.ImmutableBuffer.fromFilePath(key.file.path)
        : await ui.ImmutableBuffer.fromUint8List(await key.file.readAsBytes());
    final codec = await decode(buffer);
    try {
      final frame = await codec.getNextFrame();
      return ImageInfo(
        image: frame.image,
        scale: key.scale,
        debugLabel: key.file.path,
      );
    } finally {
      codec.dispose();
    }
  }
}

/// A reference-counted lease for a validated private wallpaper snapshot.
/// The file lives only while a viewport or startup warm-up owns a lease.
final class WallpaperSnapshotLease {
  WallpaperSnapshotLease._(this._entry);

  final _SharedWallpaperSnapshot _entry;
  bool _released = false;

  String get path => _entry.snapshot.path;
  String get identity => _entry.identity;

  Future<void> release() async {
    if (_released) return;
    _released = true;
    await WallpaperSnapshotCache._release(_entry);
  }
}

final class _SharedWallpaperSnapshot {
  _SharedWallpaperSnapshot(this.identity, this.snapshot);

  final String identity;
  final WallpaperFileSnapshot snapshot;
  int references = 0;
  bool disposed = false;
}

/// Shares admitted private files while their viewports or warm-up remain alive.
/// Idle files are released immediately; decoded images retain Flutter's bounded
/// ImageCache policy. This registry adds no timer or independent image cache.
abstract final class WallpaperSnapshotCache {
  WallpaperSnapshotCache._();

  static final Map<String, _SharedWallpaperSnapshot> _ready = {};
  static final Map<String, Future<_SharedWallpaperSnapshot?>> _pending = {};
  static final Map<String, int> _pathEpoch = {};
  static int _clearGeneration = 0;

  /// Lets a visible owner distinguish cancellation from an invalid source.
  static int get clearGeneration => _clearGeneration;

  /// Metadata changes select a new admission before a cached provider is used.
  static String? identityFor(String path) {
    if (path.isEmpty) return null;
    try {
      final stat = File(path).statSync();
      if (stat.type != FileSystemEntityType.file) return null;
      return '$path|${stat.size}|${stat.modified.microsecondsSinceEpoch}|'
          '${stat.changed.microsecondsSinceEpoch}';
    } catch (_) {
      return null;
    }
  }

  /// A pushed route borrows the existing private file in its first build.
  static WallpaperSnapshotLease? tryAcquire(String path) {
    final identity = identityFor(path);
    final entry = identity == null ? null : _ready[identity];
    if (entry == null || entry.disposed) return null;
    entry.references++;
    return WallpaperSnapshotLease._(entry);
  }

  /// Concurrent owners join the same admission. A file-watch cancellation joins
  /// its replacement; a real admission failure stops rather than retrying.
  static Future<WallpaperSnapshotLease?> acquire(String path) async {
    final clearGeneration = _clearGeneration;
    while (clearGeneration == _clearGeneration) {
      final identity = identityFor(path);
      if (identity == null) return null;
      final pathEpoch = _pathEpoch[path] ?? 0;
      final existing = _ready[identity];
      if (existing != null && !existing.disposed) {
        existing.references++;
        return WallpaperSnapshotLease._(existing);
      }
      final pending = _pending[identity] ??= _create(
        identity,
        path,
        pathEpoch,
        clearGeneration,
      );
      final entry = await pending;
      if (identical(_pending[identity], pending)) _pending.remove(identity);
      // Memory-pressure/explicit clearing cancels this caller as well.
      if (clearGeneration != _clearGeneration) return null;
      // Multiple viewports may receive the same file-watch event. All owners
      // must join the newest admission instead of leaving one route gray.
      if (pathEpoch != (_pathEpoch[path] ?? 0)) continue;
      if (entry == null || entry.disposed) return null;
      entry.references++;
      return WallpaperSnapshotLease._(entry);
    }
    return null;
  }

  static Future<_SharedWallpaperSnapshot?> _create(
    String identity,
    String path,
    int pathEpoch,
    int clearGeneration,
  ) async {
    try {
      final snapshot = await WallpaperImportService.snapshotFile(path);
      if (snapshot == null ||
          pathEpoch != (_pathEpoch[path] ?? 0) ||
          clearGeneration != _clearGeneration ||
          identityFor(path) != identity) {
        if (snapshot != null) await snapshot.dispose();
        return null;
      }
      final entry = _SharedWallpaperSnapshot(identity, snapshot);
      _ready[identity] = entry;
      return entry;
    } catch (_) {
      return null;
    }
  }

  /// File-watch invalidation is local to this source; other files keep loading.
  static void invalidate(String path) {
    _pathEpoch[path] = (_pathEpoch[path] ?? 0) + 1;
    final prefix = '$path|';
    for (final key in _ready.keys.toList()) {
      if (!key.startsWith(prefix)) continue;
      final entry = _ready.remove(key)!;
      if (entry.references == 0) unawaited(_remove(entry));
    }
    for (final key in _pending.keys.toList()) {
      if (key.startsWith(prefix)) _pending.remove(key);
    }
  }

  static Future<void> _remove(_SharedWallpaperSnapshot entry) async {
    if (identical(_ready[entry.identity], entry)) _ready.remove(entry.identity);
    if (entry.disposed) return;
    entry.disposed = true;
    await entry.snapshot.dispose();
  }

  static Future<void> _release(_SharedWallpaperSnapshot entry) async {
    if (entry.references > 0) entry.references--;
    if (entry.references == 0) await _remove(entry);
  }

  /// Active owners keep their private file until their final release. Pending
  /// admissions are invalidated and future callers start a fresh generation.
  static void clear() {
    _clearGeneration++;
    _pathEpoch.clear();
    _pending.clear();
    for (final entry in _ready.values.toList()) {
      _ready.remove(entry.identity);
      if (entry.references == 0) unawaited(_remove(entry));
    }
  }
}
