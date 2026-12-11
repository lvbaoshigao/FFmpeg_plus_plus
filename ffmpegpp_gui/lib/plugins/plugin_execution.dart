import 'dart:convert';

import 'plugin_analysis.dart';
import 'plugin_runtime.dart';

/// Returns the explicit successful no-output reason, or null for an operation.
/// A malformed/mixed response is always an error, even for optional nodes.
String? pluginNoOutputReason(
  Map<String, dynamic> result, {
  required String outputPolicy,
}) {
  if (!result.containsKey('output')) return null;
  final output = result['output'];
  if (outputPolicy != 'optional' ||
      result.length != 1 ||
      output is! Map ||
      output.length != 2 ||
      output['status'] != 'none' ||
      output['reason'] is! String) {
    throw const FormatException(
      'Invalid or undeclared plugin no-output result.',
    );
  }
  final reason = output['reason'] as String;
  if (reason.trim().isEmpty ||
      reason.length > 2048 ||
      reason.contains('\u0000')) {
    throw const FormatException(
      'Plugin no-output result requires a valid reason.',
    );
  }
  return reason.trim();
}

/// Host operations discovered from this backend, never from a saved graph.
final class PluginExecutionCapabilities {
  const PluginExecutionCapabilities() : _ffmpeg = null, analysis = null;

  PluginExecutionCapabilities._(this._ffmpeg, [this.analysis]);

  final Map<String, dynamic>? _ffmpeg;
  final PluginAnalysisCapabilities? analysis;

  static const legacyOperations = [
    'media.copy',
    'audio.volume',
    'video.flip',
    'video.scale',
  ];

  factory PluginExecutionCapabilities.fromBackendResponse(
    Map<String, dynamic> response,
  ) {
    final legacy = _legacyFromBackendResponse(response);
    final data = response['data'];
    final analysis =
        response['success'] == true &&
            data is Map &&
            data['available'] == true &&
            data['api_version'] is int &&
            data['api_version'] == 1
        ? PluginAnalysisCapabilities.fromBackend(data['media_analysis'])
        : null;
    return PluginExecutionCapabilities._(legacy._ffmpeg, analysis);
  }

  static PluginExecutionCapabilities _legacyFromBackendResponse(
    Map<String, dynamic> response,
  ) {
    final data = response['data'];
    if (response['success'] != true ||
        data is! Map ||
        data['available'] != true) {
      return const PluginExecutionCapabilities();
    }
    final value = data['ffmpeg'];
    if (value is! Map ||
        value['api_version'] is! int ||
        value['api_version'] != 1) {
      return const PluginExecutionCapabilities();
    }
    const maxima = {
      'max_arguments': 128,
      'max_argument_bytes': 8192,
      'max_total_argument_bytes': 32768,
    };
    final normalized = <String, dynamic>{'api_version': 1};
    for (final entry in maxima.entries) {
      final limit = value[entry.key];
      if (limit is! int || limit < 1 || limit > entry.value) {
        return const PluginExecutionCapabilities();
      }
      normalized[entry.key] = limit;
    }
    for (final key in const ['options', 'filters']) {
      final items = value[key];
      if (items is! List ||
          items.length > 1024 ||
          items.any(
            (item) => item is! String || item.isEmpty || item.length > 128,
          ) ||
          items.toSet().length != items.length) {
        return const PluginExecutionCapabilities();
      }
      normalized[key] = List<String>.unmodifiable(items.cast<String>());
    }
    // Native execution remains authoritative. Preserve only complete, bounded
    // budget declarations; older backends may omit this additive field.
    if (value.containsKey('resource_limits')) {
      const resourceMaxima = {
        'max_wall_time_sec': 600,
        'max_output_bytes': 512 * 1024 * 1024,
        'max_buffered_media_bytes': 256 * 1024 * 1024,
      };
      final rawLimits = value['resource_limits'];
      if (rawLimits is! Map ||
          rawLimits.length != resourceMaxima.length ||
          rawLimits.keys.any((key) => !resourceMaxima.containsKey(key))) {
        return const PluginExecutionCapabilities();
      }
      final limits = <String, int>{};
      for (final entry in resourceMaxima.entries) {
        final limit = rawLimits[entry.key];
        if (limit is! int || limit < 1 || limit > entry.value) {
          return const PluginExecutionCapabilities();
        }
        limits[entry.key] = limit;
      }
      normalized['resource_limits'] = Map<String, int>.unmodifiable(limits);
    }
    return PluginExecutionCapabilities._(Map.unmodifiable(normalized));
  }

  bool get supportsFfmpeg => _ffmpeg != null;

  Map<String, dynamic> toRequestHost({bool includeAnalysis = false}) => {
    'api_version': 1,
    'operations': [...legacyOperations, if (supportsFfmpeg) 'ffmpeg.execute'],
    ...PluginHostCapabilities.toJson(),
    if (includeAnalysis && analysis != null) ...{
      'capabilities': [
        ...PluginHostCapabilities.supported,
        pluginMediaAnalysisCapability,
      ]..sort(),
      'media_analysis': analysis!.toJson(),
    },
    'file_context': {'api_version': 1},
    'optional_output': {'api_version': 1},
    if (_ffmpeg case final ffmpeg?)
      'ffmpeg': {
        ...ffmpeg,
        'options': List<String>.of(ffmpeg['options'] as List<String>),
        'filters': List<String>.of(ffmpeg['filters'] as List<String>),
        if (ffmpeg['resource_limits'] != null)
          'resource_limits': Map<String, int>.from(
            ffmpeg['resource_limits'] as Map,
          ),
      },
  };

  /// Native validation remains authoritative for option arity and filter safety.
  List<String> validateFfmpegResult(Map<String, dynamic> result) {
    final ffmpeg = _ffmpeg;
    if (ffmpeg == null) {
      throw const FormatException(
        'This backend does not support ffmpeg.execute.',
      );
    }
    final arguments = result['arguments'];
    if (result.length != 2 ||
        result['operation'] != 'ffmpeg.execute' ||
        arguments is! List ||
        arguments.length > (ffmpeg['max_arguments'] as int)) {
      throw const FormatException('Invalid ffmpeg.execute result.');
    }
    var totalBytes = 0;
    final normalized = <String>[];
    for (final argument in arguments) {
      if (argument is! String || argument.contains('\u0000')) {
        throw const FormatException(
          'FFmpeg arguments must be strings without NUL.',
        );
      }
      final bytes = utf8.encode(argument).length;
      totalBytes += bytes;
      if (bytes > (ffmpeg['max_argument_bytes'] as int) ||
          totalBytes > (ffmpeg['max_total_argument_bytes'] as int)) {
        throw const FormatException(
          'FFmpeg arguments exceed the backend limits.',
        );
      }
      normalized.add(argument);
    }
    return normalized;
  }
}
