import 'plugin_manifest.dart';

/// Returns the host's current UI locale. Read once per logical invocation.
typedef PluginLocaleProvider = String Function();

/// Host-owned locale context carried by the existing JSON ABI.
class PluginHostLocale {
  final String locale;
  const PluginHostLocale._(this.locale);

  factory PluginHostLocale.fromLocale(String value) {
    try {
      return PluginHostLocale._(normalizePluginLocale(value));
    } on FormatException {
      return const PluginHostLocale._('en');
    }
  }

  String get language => locale.split('-').first;
  Map<String, dynamic> toJson() => {'language': language, 'locale': locale};
}

/// Host feature negotiation. These names never grant file or network access.
class PluginHostCapabilities {
  // Runtime-bound analysis is known to manifests, but has no ambient authority.
  static final supported = Set<String>.unmodifiable(
    pluginSupportedCapabilities.where((name) => name != 'media_analysis.v1'),
  );

  static Map<String, dynamic> toJson() => {
    'capabilities': supported.toList()..sort(),
  };
}

/// Queue admission (10 s), module setup (5 s), and reply delivery (5 s)
/// are host limits, independent of the declared guest execution limit.
Duration nativePluginTransportTimeout(PluginLimits limits) =>
    Duration(milliseconds: 20000 + limits.timeMs);

/// The sole executable boundary. Native backends enforce WASM memory/fuel/time.
abstract class PluginRuntime {
  Future<Map<String, dynamic>> invoke(
    String modulePath,
    String entry,
    Map<String, dynamic> request,
    PluginLimits limits,
  );
}

typedef PluginRuntimeCallback = Future<Map<String, dynamic>> Function(
  String modulePath,
  String entry,
  Map<String, dynamic> request,
  PluginLimits limits,
);

class CallbackPluginRuntime implements PluginRuntime {
  final PluginRuntimeCallback callback;
  const CallbackPluginRuntime(this.callback);

  @override
  Future<Map<String, dynamic>> invoke(
    String modulePath,
    String entry,
    Map<String, dynamic> request,
    PluginLimits limits,
  ) => callback(modulePath, entry, request, limits);
}

/// Timing comes from the trusted backend envelope, outside guest JSON.
class PluginRuntimeResult {
  final Map<String, dynamic> response;
  final int guestMicroseconds;
  const PluginRuntimeResult(this.response, this.guestMicroseconds);
}

abstract class MeteredPluginRuntime implements PluginRuntime {
  /// [taskId] correlates Node_execute cancellation outside the guest request.
  Future<PluginRuntimeResult> invokeMetered(
    String modulePath,
    String entry,
    Map<String, dynamic> request,
    PluginLimits limits, {
    String? taskId,
  });
}

typedef NativePluginRuntimeCallback = Future<Map<String, dynamic>> Function(
  String modulePath,
  String entry,
  Map<String, dynamic> request,
  PluginLimits limits, {
  String? taskId,
});

/// The callback must return the complete backend reply, including success, data
/// and execution metadata. Never accept timing fields supplied by guest data.
class NativePluginRuntime implements MeteredPluginRuntime {
  final NativePluginRuntimeCallback callback;
  const NativePluginRuntime(this.callback);

  @override
  Future<Map<String, dynamic>> invoke(
    String modulePath,
    String entry,
    Map<String, dynamic> request,
    PluginLimits limits,
  ) async => (await invokeMetered(modulePath, entry, request, limits)).response;

  @override
  Future<PluginRuntimeResult> invokeMetered(
    String modulePath,
    String entry,
    Map<String, dynamic> request,
    PluginLimits limits, {
    String? taskId,
  }) async {
    final clock = Stopwatch()..start();
    final reply = await callback(
      modulePath,
      entry,
      request,
      limits,
      taskId: taskId,
    );
    if (reply['success'] != true) {
      throw PluginException.fromBackendReply(reply);
    }
    final data = reply['data'];
    if (data is! Map<String, dynamic>) {
      throw const PluginException(
        'The native plugin runtime returned an invalid response.',
        code: 'invalid_response',
        stage: 'runtime.response',
      );
    }
    final execution = reply['execution'];
    final elapsed = execution is Map ? execution['guest_us'] : null;
    if (elapsed != null && (elapsed is! int || elapsed < 0)) {
      throw const PluginException(
        'The native plugin runtime returned invalid execution timing.',
        code: 'invalid_response',
        stage: 'runtime.response',
      );
    }
    // Older backends do not expose trusted timing. Keep their conservative wall
    // accounting, including their own guest watchdog, instead of trusting data.
    return PluginRuntimeResult(
      data,
      elapsed as int? ?? clock.elapsedMicroseconds,
    );
  }
}

/// Allows data-only packages to be used when a native runtime is unavailable.
class UnavailablePluginRuntime implements PluginRuntime {
  const UnavailablePluginRuntime();

  @override
  Future<Map<String, dynamic>> invoke(
    String modulePath,
    String entry,
    Map<String, dynamic> request,
    PluginLimits limits,
  ) async => throw const PluginException(
    'The WebAssembly runtime is unavailable on this platform.',
    code: 'runtime_unavailable',
  );
}

/// A terminal lifecycle event. Observers cannot affect plugin state or grants.
class PluginLogEvent {
  final String stage;
  final String? pluginId;
  final bool success;
  final int elapsedMs;
  final PluginException? error;
  const PluginLogEvent({
    required this.stage,
    required this.success,
    required this.elapsedMs,
    this.pluginId,
    this.error,
  });

  String message(String language) {
    final zh = language.toLowerCase().startsWith('zh');
    final operation = switch (stage) {
      'load' => zh ? '加载插件' : 'Load plugins',
      'install' => zh ? '安装插件' : 'Install plugin',
      'enable' => zh ? '启用插件' : 'Enable plugin',
      'disable' => zh ? '停用插件' : 'Disable plugin',
      'validate' => zh ? '验证插件' : 'Validate plugin',
      _ => stage,
    };
    final status = success ? (zh ? '成功' : 'succeeded') : (zh ? '失败' : 'failed');
    final identity = pluginId == null ? '' : ' ($pluginId)';
    final details = error == null ? '' : '\n${error!.displayMessage(language)}';
    final separator = zh ? '' : ' ';
    return '$operation$separator$status$identity [stage=$stage, elapsed_ms=$elapsedMs]$details';
  }
}

class PluginException implements Exception {
  final String message;
  final String code;
  final String? stage;
  const PluginException(this.message, {this.code = 'plugin_error', this.stage});

  factory PluginException.fromError(Object error) => error is PluginException
      ? error
      : PluginException(
          error.toString(),
          code: error is FormatException ? 'invalid_response' : 'plugin_error',
        );

  factory PluginException.fromStoredError(String value) {
    final match = RegExp(
      r'^\[([a-z0-9_]+)\](?: \[stage=([^\]]+)\])? (.*)$',
      dotAll: true,
    ).firstMatch(value);
    return match == null
        ? PluginException(value, code: _legacyCode(value))
        : PluginException(match[3]!, code: match[1]!, stage: match[2]);
  }

  PluginException atStage(String value) => PluginException(
    message,
    code: code,
    stage: stage == null ? value : '$value/$stage',
  );

  factory PluginException.fromBackendReply(Map<String, dynamic> reply) {
    final message = reply['error'] is String
        ? reply['error'] as String
        : 'WebAssembly plugin execution failed.';
    final code = reply['error_code'];
    final stage = reply['error_stage'];
    return PluginException(
      message,
      code: code is String ? code : _legacyCode(message),
      stage: stage is String ? stage : 'runtime',
    );
  }

  static String _legacyCode(String message) {
    if (message.contains('WAMR is unavailable')) return 'runtime_unavailable';
    if (message.contains('runtime busy')) return 'runtime_busy';
    if (message.contains('time limit exceeded')) return 'timeout';
    if (message.contains('invocation cancelled')) return 'cancelled';
    if (message == 'Plugin invocation timed out.') return 'timeout';
    return 'runtime_failure';
  }

  String get diagnostic =>
      '[$code]${stage == null ? '' : ' [stage=$stage]'} $message';

  String displayMessage(String language) {
    final zh = language.toLowerCase().startsWith('zh');
    final summary = switch (code) {
      'timeout' =>
        zh ? '插件执行超过运行时间限制。' : 'Plugin execution exceeded its time limit.',
      'host_timeout' =>
        zh
            ? '插件宿主等待或准备超时。'
            : 'The plugin host timed out while waiting or preparing.',
      'runtime_busy' =>
        zh
            ? '插件运行环境繁忙，请稍后重试。'
            : 'The plugin runtime is busy. Try again shortly.',
      'runtime_unavailable' => zh ? '当前原生后端不支持 WebAssembly 插件。请更新应用。' : 'This native backend does not support WebAssembly plugins. Update the app.',
      'cancelled' || 'feature_disabled' =>
        zh
            ? '插件操作已取消或插件功能已关闭。'
            : 'The plugin operation was cancelled or plugins are disabled.',
      'metadata_mismatch' || 'invalid_response' => zh ? '插件返回的信息与声明不符或格式无效。' : 'The plugin returned invalid information or information that differs from its manifest.',
      'app_incompatible' ||
      'capability_unavailable' => zh ? '此插件与当前应用或后端功能不兼容。' : 'This plugin is incompatible with the current app or backend capabilities.',
      'permission_denied' || 'preview_acknowledgement' =>
        zh
            ? '请检查插件授权并确认启用提示。'
            : 'Review plugin permissions and confirm the enable prompt.',
      'dependency_missing' ||
      'dependency_version' ||
      'dependency_cycle' => zh ? '插件依赖不满足要求，请检查依赖插件。' : 'Plugin dependencies are not satisfied. Check the required plugins.',
      _ =>
        zh
            ? '插件操作失败，请查看诊断信息。'
            : 'The plugin operation failed. Check the diagnostic details.',
    };
    return '$summary\n${zh ? '诊断' : 'Diagnostic'}: $diagnostic';
  }

  @override
  String toString() => diagnostic;
}
