import 'dart:io';

import '../models/models.dart';

/// Host-owned metadata. Absolute paths never cross the guest boundary.
final class PluginFileContext {
  const PluginFileContext._(this.phase, this.source, this.input);

  final String phase;
  final Map<String, dynamic>? source;
  final Map<String, dynamic>? input;

  factory PluginFileContext.design({
    VideoFile? source,
    bool inputIsSource = false,
  }) {
    final metadata = source == null || source.filepath.isEmpty
        ? null
        : _metadata(
            source.filename.isEmpty ? source.filepath : source.filename,
            provenance: 'source',
            mediaType: source.parsed ? source.fileMediaType.name : null,
            size: source.parsed && source.sizeMb.isFinite && source.sizeMb > 0
                ? (source.sizeMb * 1024 * 1024).round()
                : null,
            info: source.parsed
                ? {
                    'duration': source.duration,
                    'width': source.width,
                    'height': source.height,
                    'codec': source.codec,
                    'audio_codec': source.audioCodec,
                  }
                : null,
          );
    return PluginFileContext._(
      'design',
      metadata,
      inputIsSource && metadata != null
          ? {...metadata, 'provenance': 'current'}
          : null,
    );
  }

  /// Rebuilt for every invocation, including retries and loop iterations.
  /// Probe failure leaves unknown fields null; a missing current input fails.
  static Future<PluginFileContext> forExecution({
    required String sourcePath,
    required String inputPath,
    String? sourceMediaType,
    String? inputMediaType,
    Future<Map<String, dynamic>?> Function(String)? probe,
    void Function()? checkActive,
  }) async {
    Future<Map<String, dynamic>?> inspect(
      String path,
      String provenance,
      String? mediaType, {
      required bool requiredFile,
    }) async {
      checkActive?.call();
      if (path.isEmpty) {
        if (requiredFile) {
          throw const FormatException('Plugin current input is missing.');
        }
        return null;
      }
      final stat = await File(path).stat();
      checkActive?.call();
      if (stat.type != FileSystemEntityType.file) {
        if (requiredFile) {
          throw const FormatException(
            'Plugin current input is not a regular file.',
          );
        }
        return null;
      }
      Map<String, dynamic>? info;
      if (probe != null) {
        // Probe errors are metadata failures, never evidence of zero duration.
        try {
          final response = await probe(path);
          if (response?['success'] == true && response?['data'] is Map) {
            info = Map<String, dynamic>.from(response!['data'] as Map);
          }
        } catch (_) {
          checkActive?.call();
        }
      }
      checkActive?.call();
      // The file can disappear while probing. Do not execute against stale data.
      final latest = await File(path).stat();
      checkActive?.call();
      if (latest.type != FileSystemEntityType.file) {
        if (requiredFile) {
          throw const FormatException('Plugin current input disappeared.');
        }
        return null;
      }
      if (latest.size != stat.size ||
          latest.modified != stat.modified ||
          latest.changed != stat.changed) {
        info = null; // A changing file cannot carry an older probe snapshot.
      }
      return _metadata(
        path,
        provenance: provenance,
        // Declared graph types are not a substitute for a successful probe.
        // The optional mediaType hint is intentionally not reported as fact.
        size: latest.size,
        info: info,
      );
    }

    final current = await inspect(
      inputPath,
      'current',
      inputMediaType,
      requiredFile: true,
    );
    final original = sourcePath == inputPath
        ? {...current!, 'provenance': 'source'}
        : await inspect(
            sourcePath,
            'source',
            sourceMediaType,
            requiredFile: false,
          );
    return PluginFileContext._('execute', original, current);
  }

  Map<String, dynamic> toJson() => {
    'schema_version': 1,
    'phase': phase,
    'source': source == null ? null : Map<String, dynamic>.from(source!),
    'input': input == null ? null : Map<String, dynamic>.from(input!),
  };

  static Map<String, dynamic> _metadata(
    String path, {
    required String provenance,
    String? mediaType,
    int? size,
    Map<String, dynamic>? info,
  }) {
    final name = path.split('\\').last.split('/').last;
    final dot = name.lastIndexOf('.');
    final probedType = info?['media_type'];
    return {
      'name': name,
      'extension': dot > 0 && dot < name.length - 1
          ? name.substring(dot + 1).toLowerCase()
          : null,
      'media_type': const ['video', 'audio', 'image'].contains(probedType)
          ? probedType
          : (const ['video', 'audio', 'image'].contains(mediaType)
                ? mediaType
                : null),
      'size_bytes': size,
      'duration_seconds': _positiveNumber(info?['duration']),
      'width': _positiveInt(info?['width']),
      'height': _positiveInt(info?['height']),
      'video_codec': _knownString(info?['codec']),
      'audio_codec': _knownString(info?['audio_codec']),
      'provenance': provenance,
    };
  }

  static num? _positiveNumber(dynamic value) =>
      value is num && value.isFinite && value > 0 ? value : null;
  static int? _positiveInt(dynamic value) =>
      value is int && value > 0 ? value : null;
  static String? _knownString(dynamic value) =>
      value is String &&
          value.isNotEmpty &&
          !const ['n/a', 'unknown', '-'].contains(value.toLowerCase())
      ? value
      : null;
}
