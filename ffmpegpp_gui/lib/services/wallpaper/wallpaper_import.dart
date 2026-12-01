import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../wallpaper_image_optimizer.dart';

final class WallpaperImportException implements Exception {
  const WallpaperImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A decoded, single-frame PNG prepared by the host. Creating this object never
/// writes a file or changes AppConfig, so cancelling a preview has no effects.
final class PreparedWallpaper {
  PreparedWallpaper._(this.pngBytes, this.width, this.height);
  final Uint8List pngBytes;
  final int width;
  final int height;
}

final class _ValidatedWallpaperBytes {
  const _ValidatedWallpaperBytes(this.bytes, this.extension);
  final Uint8List bytes;
  final String extension;
}

/// A private random snapshot owned by one active wallpaper viewport or thumbnail.
final class WallpaperFileSnapshot {
  WallpaperFileSnapshot._(this._directory, this.path);
  final Directory _directory;
  final String path;
  bool _disposed = false;
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await _directory.delete(recursive: true);
    } on FileSystemException {
      /* Best effort after OS cleanup. */
    }
  }
}

/// Shared admission for plugin assets, local files, SAF streams and old settings.
/// Input bytes, source pixels, animation frames and concurrent work are bounded
/// independently. Failure is terminal: callers must never copy the raw source.
abstract final class WallpaperImportService {
  static const maxPluginSourceBytes = 16 * 1024 * 1024;
  static const maxSourceBytes = 32 * 1024 * 1024;
  static const maxSourcePixels = 32 * 1024 * 1024;
  static const maxOutputPixels = 2 * 1024 * 1024;
  static int _inFlightBytes = 0;

  static Future<Uint8List> readBounded(
    Stream<List<int>> source, {
    int maxBytes = maxSourceBytes,
  }) async {
    if (maxBytes <= 0 || maxBytes > maxSourceBytes) {
      throw const WallpaperImportException('Invalid wallpaper byte budget.');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in source) {
      if (chunk.length > maxBytes - builder.length) {
        throw const WallpaperImportException(
          'Wallpaper exceeds its byte budget.',
        );
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static String _format(Uint8List bytes) {
    bool starts(List<int> magic) =>
        bytes.length >= magic.length &&
        List.generate(
          magic.length,
          (i) => bytes[i] == magic[i],
        ).every((v) => v);
    if (starts(const [137, 80, 78, 71, 13, 10, 26, 10])) return 'png';
    if (starts(const [255, 216, 255])) return 'jpeg';
    if (bytes.length >= 12 &&
        starts(const [82, 73, 70, 70]) &&
        bytes[8] == 87 &&
        bytes[9] == 69 &&
        bytes[10] == 66 &&
        bytes[11] == 80) {
      return 'webp';
    }
    if (starts(const [66, 77])) return 'bmp';
    throw const WallpaperImportException(
      'Unsupported wallpaper image signature.',
    );
  }

  static Future<PreparedWallpaper> prepare(
    Uint8List bytes, {
    required String fileName,
    required int maxWidth,
    required int maxHeight,
    int maxBytes = maxPluginSourceBytes,
    bool allowBmp = false,
  }) async {
    if (maxBytes <= 0 ||
        maxBytes > maxSourceBytes ||
        bytes.isEmpty ||
        bytes.length > maxBytes ||
        maxWidth <= 0 ||
        maxHeight <= 0) {
      throw const WallpaperImportException(
        'Wallpaper exceeds its byte or size budget.',
      );
    }
    final extension = fileName.split('.').last.toLowerCase();
    final expected = extension == 'jpg' ? 'jpeg' : extension;
    if (!{'png', 'jpeg', 'webp', if (allowBmp) 'bmp'}.contains(expected) ||
        _format(bytes) != expected) {
      throw const WallpaperImportException(
        'Wallpaper extension and image format must agree.',
      );
    }
    if (_inFlightBytes + bytes.length > maxSourceBytes) {
      throw const WallpaperImportException(
        'Wallpaper import is busy; try again.',
      );
    }
    _inFlightBytes += bytes.length;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (descriptor.width <= 0 ||
          descriptor.height <= 0 ||
          descriptor.width * descriptor.height > maxSourcePixels) {
        throw const WallpaperImportException(
          'Wallpaper source exceeds 32 megapixels.',
        );
      }
      final target = WallpaperImageOptimizer.targetSize(
        descriptor.width,
        descriptor.height,
        maxWidth: maxWidth,
        maxHeight: maxHeight,
      );
      if (target == null) {
        throw const WallpaperImportException('Invalid wallpaper dimensions.');
      }
      codec = await descriptor.instantiateCodec(
        targetWidth: target.width,
        targetHeight: target.height,
      );
      // Animated codecs can ignore target dimensions. Check before getNextFrame.
      if (codec.frameCount != 1) {
        throw const WallpaperImportException(
          'Animated wallpapers are not supported.',
        );
      }
      image = (await codec.getNextFrame()).image;
      if (image.width * image.height > maxOutputPixels ||
          image.width > maxWidth ||
          image.height > maxHeight) {
        throw const WallpaperImportException(
          'Wallpaper decoder exceeded its target budget.',
        );
      }
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null || data.lengthInBytes > maxPluginSourceBytes) {
        throw const WallpaperImportException('Wallpaper optimization failed.');
      }
      return PreparedWallpaper._(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        image.width,
        image.height,
      );
    } on WallpaperImportException {
      rethrow;
    } catch (_) {
      throw const WallpaperImportException(
        'Wallpaper could not be decoded or optimized.',
      );
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
      _inFlightBytes -= bytes.length;
    }
  }

  static Future<bool> validateFile(String path) async =>
      await _readAdmittedFile(path) != null;

  /// Reuses exactly the bytes that passed admission. ImageProvider never reopens
  /// the untrusted source. Each owner must dispose this short-lived snapshot.
  static Future<WallpaperFileSnapshot?> snapshotFile(String path) async {
    final admitted = await _readAdmittedFile(path);
    if (admitted == null) return null;
    Directory? directory;
    try {
      directory = await Directory.systemTemp.createTemp('ffmpegpp-wallpaper-');
      final file = File('${directory.path}/source.${admitted.extension}');
      await file.writeAsBytes(admitted.bytes, flush: true);
      return WallpaperFileSnapshot._(directory, file.path);
    } catch (_) {
      if (directory != null) {
        try {
          await directory.delete(recursive: true);
        } on FileSystemException {
          /* OS cleanup may have won. */
        }
      }
      return null;
    }
  }

  /// Legacy user animations remain supported only within a small raster budget.
  /// New plugin imports always use the stricter single-frame [prepare] path.
  static Future<_ValidatedWallpaperBytes?> _readAdmittedFile(
    String path,
  ) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    var reserved = 0;
    try {
      final file = File(path);
      if (await file.length() > maxSourceBytes) return null;
      final bytes = await readBounded(file.openRead());
      if (bytes.isEmpty || _inFlightBytes + bytes.length > maxSourceBytes) {
        return null;
      }
      final extension = path.split('.').last.toLowerCase();
      final expected = extension == 'jpg' ? 'jpeg' : extension;
      final gif =
          bytes.length >= 6 &&
          bytes[0] == 71 &&
          bytes[1] == 73 &&
          bytes[2] == 70 &&
          bytes[3] == 56 &&
          (bytes[4] == 55 || bytes[4] == 57) &&
          bytes[5] == 97;
      if (gif ? expected != 'gif' : _format(bytes) != expected) return null;
      reserved = bytes.length;
      _inFlightBytes += reserved;
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final pixels = descriptor.width * descriptor.height;
      if (pixels <= 0 || pixels > maxSourcePixels) return null;
      final target = WallpaperImageOptimizer.targetSize(
        descriptor.width,
        descriptor.height,
        maxWidth: 2048,
        maxHeight: 2048,
      )!;
      codec = await descriptor.instantiateCodec(
        targetWidth: target.width,
        targetHeight: target.height,
      );
      if (codec.frameCount < 1 ||
          codec.frameCount > 60 ||
          (codec.frameCount > 1 &&
              (pixels > maxOutputPixels ||
                  pixels * codec.frameCount > maxSourcePixels))) {
        return null;
      }
      image = (await codec.getNextFrame()).image;
      if (image.width * image.height > maxOutputPixels) return null;
      if (codec.frameCount > 1) {
        return _ValidatedWallpaperBytes(bytes, expected);
      }
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null || png.lengthInBytes > maxPluginSourceBytes) return null;
      return _ValidatedWallpaperBytes(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        'png',
      );
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
      _inFlightBytes -= reserved;
    }
  }

  static Future<Directory> backgroundDirectory() async {
    final String base;
    if (Platform.isAndroid || Platform.isIOS) {
      base = (await getApplicationDocumentsDirectory()).path;
    } else if (Platform.isWindows) {
      base = Platform.environment['APPDATA'] ?? Directory.systemTemp.path;
    } else if (Platform.isMacOS) {
      base =
          '${Platform.environment['HOME'] ?? '/tmp'}/Library/Application Support';
    } else {
      base =
          Platform.environment['XDG_DATA_HOME'] ??
          '${Platform.environment['HOME'] ?? '/tmp'}/.local/share';
    }
    return Directory('$base/FFmpeg++/background');
  }

  /// Save only host-produced bytes, independent of the plugin lifecycle. The
  /// content-addressed destination never overwrites a user's later selection.
  static Future<String> save(
    PreparedWallpaper wallpaper, {
    Directory? directory,
  }) async {
    final target = directory ?? await backgroundDirectory();
    await target.create(recursive: true);
    final digest = sha256.convert(wallpaper.pngBytes).toString();
    final file = File('${target.path}/wallpaper_$digest.png');
    if (await FileSystemEntity.type(file.path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw const WallpaperImportException(
        'Wallpaper destination must not be a symbolic link.',
      );
    }
    if (await file.exists()) {
      if (await file.length() <= maxPluginSourceBytes &&
          sha256
                  .convert(
                    await readBounded(
                      file.openRead(),
                      maxBytes: maxPluginSourceBytes,
                    ),
                  )
                  .toString() ==
              digest) {
        return file.path;
      }
      throw const WallpaperImportException(
        'Existing wallpaper copy has changed.',
      );
    }
    final staging = await target.createTemp('.wallpaper-');
    try {
      final pending = File('${staging.path}/optimized.png');
      await pending.writeAsBytes(wallpaper.pngBytes, flush: true);
      await pending.rename(file.path);
      return file.path;
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }
}
