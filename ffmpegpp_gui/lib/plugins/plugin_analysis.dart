import 'dart:convert';
import 'dart:io';

import 'plugin_permissions.dart';
import 'plugin_runtime.dart';

const pluginMediaAnalysisCapability = 'media_analysis.v1';

/// Only a validated backend declaration can construct an analysis capability.
final class PluginAnalysisCapabilities {
  PluginAnalysisCapabilities._(this.analyzers, this.limits);

  static const maxima = {
    'max_wall_time_ms': 120000,
    'max_total_wall_time_ms': 240000,
    'max_requests': 3,
    'max_request_bytes': 4096,
    'max_response_bytes': 16384,
    'max_total_response_bytes': 49152,
    'max_media_duration_seconds': 14400,
    'max_crop_samples': 12,
  };
  final Set<String> analyzers;
  final Map<String, int> limits;

  static PluginAnalysisCapabilities? fromBackend(Object? value) {
    if (value is! Map ||
        !_hasKeys(value, const {'api_version', 'analyzers', 'limits'}) ||
        value['api_version'] is! int ||
        value['api_version'] != 1) {
      return null;
    }
    final analyzers = value['analyzers'];
    final limits = value['limits'];
    if (analyzers is! List ||
        analyzers.isEmpty ||
        analyzers.length > 3 ||
        analyzers.any(
          (item) => !const {'loudness', 'silence', 'crop'}.contains(item),
        ) ||
        analyzers.toSet().length != analyzers.length ||
        limits is! Map ||
        !_hasKeys(limits, maxima.keys.toSet())) {
      return null;
    }
    final normalized = <String, int>{};
    for (final entry in maxima.entries) {
      final limit = limits[entry.key];
      if (limit is! int || limit < 1 || limit > entry.value) return null;
      normalized[entry.key] = limit;
    }
    if (normalized['max_crop_samples']! < 3 ||
        normalized['max_total_wall_time_ms']! <
            normalized['max_wall_time_ms']! ||
        normalized['max_total_response_bytes']! <
            normalized['max_response_bytes']!) {
      return null;
    }
    return PluginAnalysisCapabilities._(
      Set.unmodifiable(analyzers.cast<String>()),
      Map.unmodifiable(normalized),
    );
  }

  Map<String, dynamic> toJson() => {
    'api_version': 1,
    'analyzers': analyzers.toList()..sort(),
    'limits': Map<String, int>.of(limits),
  };
}

/// Internal host services, never recovered from a graph or a guest JSON object.
typedef PluginAnalyze = Future<Map<String, dynamic>> Function(
  Map<String, dynamic> analysisRequest,
  Duration timeout,
);

final class PluginAnalysisContext {
  const PluginAnalysisContext({
    required this.taskId,
    required this.inputType,
    required this.analyze,
    required this.checkActive,
    required this.cancel,
    this.waitUntilResumed,
  });
  final String taskId;
  final String inputType;
  final PluginAnalyze analyze;
  final void Function() checkActive;
  final void Function() cancel;
  final Future<void> Function(void Function() check)? waitUntilResumed;
}

/// Retained across probe, all continuations, and the final atomic publication.
/// All identity checks are synchronous, so the last check and rename can share
/// an event-loop turn. No path or file handle is serialized to the guest.
final class PluginAnalysisInput {
  PluginAnalysisInput._(this.path, this.canonicalPath, this._stat);
  final String path;
  final String canonicalPath;
  final FileStat _stat;

  factory PluginAnalysisInput.capture(String path) {
    try {
      if (!File(path).isAbsolute ||
          FileSystemEntity.typeSync(path, followLinks: false) !=
              FileSystemEntityType.file) {
        throw const FileSystemException('Invalid input');
      }
      final canonical = File(path).resolveSymbolicLinksSync();
      final stat = File(canonical).statSync();
      if (stat.type != FileSystemEntityType.file) {
        throw const FileSystemException('Invalid input');
      }
      return PluginAnalysisInput._(path, canonical, stat);
    } on FileSystemException {
      throw const PluginException(
        'Current input is not a local regular file.',
        code: 'analysis_invalid_input',
      );
    }
  }

  void check() {
    try {
      final latest = File(path).statSync();
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
              FileSystemEntityType.file ||
          File(path).resolveSymbolicLinksSync() != canonicalPath ||
          latest.type != FileSystemEntityType.file ||
          latest.size != _stat.size ||
          latest.modified != _stat.modified ||
          latest.changed != _stat.changed) {
        throw const FileSystemException('Input changed');
      }
    } on FileSystemException {
      throw const PluginException(
        'Current input changed during execution.',
        code: 'stale_invocation',
      );
    }
  }
}

/// Closed protocol validation and dispatch, separate from permission-granted I/O.
final class PluginAnalysisHost {
  const PluginAnalysisHost();

  Future<Map<String, dynamic>> execute({
    required Map<String, dynamic> request,
    required Object? continuation,
    required PluginInvocationBudget budget,
    required void Function() checkActive,
    PluginAnalysisCapabilities? capabilities,
    PluginAnalysisContext? context,
  }) async {
    final id = request['id'];
    if (id is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$').hasMatch(id)) {
      throw const PluginException(
        'Invalid analysis request ID.',
        code: 'invalid_host_request',
      );
    }
    final limits = capabilities?.limits ?? PluginAnalysisCapabilities.maxima;
    budget.beginAnalysis(id, limits['max_requests']!, checkActive);
    // Size/depth overruns are terminal, including malformed but correlated requests.
    Map<String, dynamic> failure(String code) => {
      'id': id,
      'ok': false,
      'error': code,
    };
    Map<String, dynamic> account(Map<String, dynamic> response) {
      budget.consumeAnalysisResponse(
        _bytes(response),
        limits['max_response_bytes']!,
        limits['max_total_response_bytes']!,
      );
      return response;
    }

    try {
      _bounded(request, limits['max_request_bytes']!);
      _bounded(continuation, 8192);
      validateRequest(request, maxCropSamples: limits['max_crop_samples']!);
    } on PluginException catch (error) {
      budget.check(checkActive);
      if (error.code == 'host_budget') rethrow;
      return account(failure('invalid_host_request'));
    }
    if (capabilities == null || context == null) {
      budget.check(checkActive);
      return account(failure('analysis_unavailable'));
    }
    if (!capabilities.analyzers.contains(request['analyzer'])) {
      budget.check(checkActive);
      return account(failure('analysis_unsupported'));
    }
    final audio = request['analyzer'] != 'crop';
    if (audio
        ? !const {'audio', 'video'}.contains(context.inputType)
        : context.inputType != 'video') {
      budget.check(checkActive);
      return account(failure('analysis_unsupported_media_type'));
    }
    return budget.analyze(
      (timeout, check) async {
        check();
        context.checkActive();
        final wait = context.waitUntilResumed;
        if (wait != null) {
          await wait(check);
          check();
        }
        final Map<String, dynamic> reply;
        try {
          reply = await context.analyze(_copy(request), timeout);
        } on PluginException {
          check();
          rethrow;
        } catch (_) {
          check();
          throw const PluginException(
            'Analysis transport failed.',
            code: 'host_timeout',
          );
        }
        check();
        context.checkActive();
        final response = validateReply(
          reply,
          request,
          context.taskId,
          capabilities,
        );
        account(response);
        if (wait != null) {
          await wait(check);
          check();
        }
        context.checkActive();
        return response;
      },
      maxWallTimeMs: limits['max_wall_time_ms']!,
      maxTotalWallTimeMs: limits['max_total_wall_time_ms']!,
      checkActive: () {
        checkActive();
        context.checkActive();
      },
      cancel: context.cancel,
    );
  }

  static void validateRequest(
    Map<String, dynamic> value, {
    int maxCropSamples = 12,
  }) {
    _json(value);
    _keys(value, const {'id', 'method', 'analyzer', 'stream', 'options'});
    if (value['id'] is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$')
            .hasMatch(value['id'] as String) ||
        value['method'] != 'media.analyze') {
      _invalid();
    }
    final analyzer = value['analyzer'];
    final stream = value['stream'];
    final options = value['options'];
    if (stream is! Map || options is! Map) _invalid();
    _keys(stream, const {'type', 'index'});
    _integer(stream['index'], 0, 15);
    if (stream['type'] != (analyzer == 'crop' ? 'video' : 'audio')) _invalid();
    switch (analyzer) {
      case 'loudness':
        _keys(options, const {
          'target_i',
          'target_tp',
          'target_lra',
          'dual_mono',
        });
        _number(options['target_i'], -70, -5);
        _number(options['target_tp'], -9, 0);
        _number(options['target_lra'], 1, 50);
        if (options['dual_mono'] is! bool) _invalid();
      case 'silence':
        _keys(options, const {'threshold_db', 'min_silence_seconds'});
        _number(options['threshold_db'], -80, -20);
        _number(options['min_silence_seconds'], 0.05, 2);
      case 'crop':
        _keys(options, const {'black_threshold', 'sample_count'});
        _number(options['black_threshold'], 0, 0.25);
        _integer(options['sample_count'], 3, maxCropSamples);
      default:
        _invalid();
    }
  }

  static const _ordinaryErrors = {
    'invalid_host_request',
    'analysis_unavailable',
    'analysis_unsupported',
    'analysis_unsupported_media_type',
    'analysis_invalid_input',
    'analysis_stream_missing',
    'analysis_unsupported_input',
    'analysis_failed',
    'analysis_invalid_measurement',
  };
  static const _terminalErrors = {
    'analysis_timeout',
    'host_budget',
    'host_timeout',
    'cancelled',
    'node_disabled',
    'stale_invocation',
    'feature_disabled',
  };

  static Map<String, dynamic> validateReply(
    Map<String, dynamic> reply,
    Map<String, dynamic> request,
    String taskId,
    PluginAnalysisCapabilities capabilities,
  ) {
    // Check the would-be complete host_response size before closed-field parsing.
    final projected = reply['success'] == true
        ? {'id': request['id'], 'ok': true, 'result': reply['data']}
        : {'id': request['id'], 'ok': false, 'error': reply['error']};
    try {
      _bounded(projected, capabilities.limits['max_response_bytes']!);
    } on PluginException catch (error) {
      if (error.code == 'host_budget') rethrow;
      _invalidResponse();
    }
    if (reply['id'] != taskId ||
        reply['success'] is! bool ||
        reply.keys.any(
          (k) => !const {
            'id',
            'success',
            'data',
            'error',
            'error_code',
            'error_stage',
          }.contains(k),
        )) {
      _invalidResponse();
    }
    if (reply['success'] == false) {
      final code = reply['error_code'];
      if (code is! String ||
          reply['error'] != code ||
          reply['error_stage'] != 'media.analysis' ||
          reply.containsKey('data')) {
        _invalidResponse();
      }
      if (_terminalErrors.contains(code)) {
        throw PluginException('Analysis terminated.', code: code);
      }
      if (!_ordinaryErrors.contains(code)) _invalidResponse();
      return {'id': request['id'], 'ok': false, 'error': code};
    }
    if (!_hasKeys(reply, const {'id', 'success', 'data'})) _invalidResponse();
    try {
      _json(reply['data']);
      _validateResult(
        reply['data'],
        request,
        capabilities.limits['max_media_duration_seconds']!,
      );
    } on PluginException {
      _invalidResponse();
    }
    return {
      'id': request['id'],
      'ok': true,
      'result': _copy(reply['data'] as Map<String, dynamic>),
    };
  }

  static void _validateResult(
    Object? raw,
    Map<String, dynamic> request,
    int maxDuration,
  ) {
    if (raw is! Map) _invalid();
    _keys(raw, const {
      'api_version',
      'analyzer',
      'stream',
      'status',
      'reason',
      'data',
    });
    final stream = raw['stream'];
    if (raw['api_version'] is! int ||
        raw['api_version'] != 1 ||
        raw['analyzer'] != request['analyzer'] ||
        stream is! Map ||
        !_hasKeys(stream, const {'type', 'index'}) ||
        stream['index'] is! int ||
        stream['index'] != (request['stream'] as Map)['index'] ||
        stream['type'] != (request['stream'] as Map)['type']) {
      _invalid();
    }
    final analyzer = raw['analyzer'];
    final status = raw['status'];
    final reason = raw['reason'];
    final data = raw['data'];
    if (status == 'no_result') {
      final allowed = analyzer == 'loudness'
          ? const {'non_finite_measurement', 'measurement_out_of_range'}
          : analyzer == 'crop'
          ? const {'insufficient_samples', 'no_black_borders', 'unsafe_crop'}
          : const <String>{};
      if (data != null || !allowed.contains(reason)) _invalid();
      return;
    }
    if (reason != null || data is! Map) _invalid();
    _number(data['duration_seconds'], 0, maxDuration, positive: true);
    final duration = data['duration_seconds'] as num;
    switch (analyzer) {
      case 'loudness':
        if (status != 'ok') _invalid();
        _keys(data, const {
          'duration_seconds',
          'input_i',
          'input_tp',
          'input_lra',
          'input_thresh',
          'target_offset',
        });
        _number(data['input_i'], -99, 0);
        _number(data['input_tp'], -99, 99);
        _number(data['input_lra'], 0, 99);
        _number(data['input_thresh'], -99, 0);
        _number(data['target_offset'], -99, 99);
      case 'silence':
        _keys(data, const {
          'duration_seconds',
          'leading_silence_seconds',
          'trailing_silence_seconds',
          'trim_start_seconds',
          'trim_end_seconds',
        });
        _number(data['leading_silence_seconds'], 0, duration);
        _number(data['trailing_silence_seconds'], 0, duration);
        if (status == 'all_silent') {
          if (data['trim_start_seconds'] != null ||
              data['trim_end_seconds'] != null ||
              data['leading_silence_seconds'] != duration ||
              data['trailing_silence_seconds'] != duration) {
            _invalid();
          }
          return;
        }
        if (status != 'ok') _invalid();
        _number(data['trim_start_seconds'], 0, duration);
        _number(data['trim_end_seconds'], 0, duration);
        final start = data['trim_start_seconds'] as num;
        final end = data['trim_end_seconds'] as num;
        if (start >= end ||
            data['leading_silence_seconds'] != start ||
            ((data['trailing_silence_seconds'] as num) - (duration - end))
                    .abs() >
                1e-9) {
          _invalid();
        }
      case 'crop':
        if (status != 'ok') _invalid();
        _keys(data, const {
          'duration_seconds',
          'width',
          'height',
          'x',
          'y',
          'w',
          'h',
          'samples_requested',
          'samples_valid',
        });
        for (final name in const ['width', 'height']) {
          _integer(data[name], 2, 16384);
        }
        final width = data['width'] as int;
        final height = data['height'] as int;
        final samples = (request['options'] as Map)['sample_count'] as int;
        _integer(data['samples_requested'], samples, samples);
        _integer(
          data['samples_valid'],
          (samples + 1) ~/ 2 < 3 ? 3 : (samples + 1) ~/ 2,
          samples,
        );
        _integer(data['x'], 0, width);
        _integer(data['y'], 0, height);
        _integer(data['w'], 2, width);
        _integer(data['h'], 2, height);
        final x = data['x'] as int;
        final y = data['y'] as int;
        final w = data['w'] as int;
        final h = data['h'] as int;
        if (width * height > 67108864 ||
            [x, y, w, h].any((n) => n.isOdd) ||
            x + w > width ||
            y + h > height ||
            w * h * 4 < width * height ||
            (width - w < 2 && height - h < 2)) {
          _invalid();
        }
      default:
        _invalid();
    }
  }
}

bool _hasKeys(Map value, Set<String> keys) =>
    value.length == keys.length && value.keys.every(keys.contains);
void _keys(Map value, Set<String> keys) {
  if (!_hasKeys(value, keys)) _invalid();
}

Never _invalid() => throw const PluginException(
  'Invalid media analysis fields.',
  code: 'invalid_host_request',
);
Never _invalidResponse() => throw const PluginException(
  'Invalid analysis response.',
  code: 'invalid_response',
);
void _number(Object? value, num min, num max, {bool positive = false}) {
  if (value is! num ||
      !value.isFinite ||
      value < min ||
      value > max ||
      (positive && value <= 0)) {
    _invalid();
  }
}

void _integer(Object? value, int min, int max) {
  if (value is! int || value < min || value > max) _invalid();
}

int _bytes(Object? value) => utf8.encode(jsonEncode(value)).length;
Map<String, dynamic> _copy(Map<String, dynamic> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
void _bounded(Object? value, int maximum) {
  _json(value, budget: true);
  if (_bytes(value) > maximum) {
    throw const PluginException(
      'Analysis JSON budget exceeded.',
      code: 'host_budget',
    );
  }
}

void _json(Object? value, {int depth = 0, bool budget = false}) {
  if (depth > 16) {
    throw PluginException(
      'Analysis JSON nesting exceeded.',
      code: budget ? 'host_budget' : 'invalid_host_request',
    );
  }
  if (value is Map) {
    for (final entry in value.entries) {
      if (entry.key is! String || (entry.key as String).contains('\u0000')) {
        _invalid();
      }
      _json(entry.value, depth: depth + 1, budget: budget);
    }
  } else if (value is List) {
    for (final item in value) {
      _json(item, depth: depth + 1, budget: budget);
    }
  } else if (value is String) {
    if (value.contains('\u0000')) _invalid();
  } else if (value is num) {
    if (!value.isFinite) _invalid();
  } else if (value != null && value is! bool) {
    _invalid();
  }
}
