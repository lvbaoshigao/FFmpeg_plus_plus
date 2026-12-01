import 'dart:typed_data';

import '../services/wallpaper/wallpaper_import.dart';

/// Validate during package inspection as well as immediately before preview.
Future<void> validatePluginWallpaperBytes(
  Uint8List bytes, {
  required String path,
}) async {
  PluginWallpaperReference.fromJson({'path': path});
  await WallpaperImportService.prepare(
    bytes,
    fileName: path,
    maxWidth: 2048,
    maxHeight: 2048,
  );
}

/// An untrusted package member, never a host filesystem path or a URI.
final class PluginWallpaperReference {
  const PluginWallpaperReference._(this.path);
  final String path;

  factory PluginWallpaperReference.fromJson(Object? value) {
    if (value is! Map || value.length != 1 || value['path'] is! String) {
      throw const FormatException('Theme wallpaper must contain only a path.');
    }
    final path = value['path'] as String;
    if (path.isEmpty ||
        path.length > 240 ||
        path.startsWith('/') ||
        !RegExp(r'^[A-Za-z0-9_./-]+$').hasMatch(path) ||
        !RegExp(r'\.(png|jpe?g|webp)$', caseSensitive: false).hasMatch(path)) {
      throw const FormatException(
        'Wallpaper must be a relative PNG, JPEG or WebP package path.',
      );
    }
    for (final segment in path.split('/')) {
      if (segment.isEmpty ||
          segment == '.' ||
          segment == '..' ||
          segment.endsWith('.') ||
          RegExp(
            r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)',
            caseSensitive: false,
          ).hasMatch(segment)) {
        throw const FormatException('Unsafe wallpaper package path.');
      }
    }
    return PluginWallpaperReference._(path);
  }

  Map<String, dynamic> toJson() => {'path': path};
}
