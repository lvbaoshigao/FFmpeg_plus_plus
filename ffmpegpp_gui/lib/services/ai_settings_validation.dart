import '../models/models.dart';

/// Validation never rewrites a draft or replaces a saved custom endpoint.
String? aiHttpUrlError(
  String value, {
  required bool isZh,
  bool allowEmpty = false,
}) {
  final text = value.trim();
  if (text.isEmpty && allowEmpty) return null;
  try {
    final uri = Uri.tryParse(text);
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty &&
        uri.port > 0 &&
        uri.port <= 65535 &&
        !RegExp(r'\s').hasMatch(text) &&
        !uri.hasFragment) {
      return null;
    }
  } on FormatException {
    // An invalid port can throw even when Uri.tryParse succeeds.
  }
  return isZh
      ? '请输入有效的 HTTP(S) 地址，例如 http://localhost:11434/v1'
      : 'Enter a valid HTTP(S) URL, such as http://localhost:11434/v1';
}

String? aiApiPathError(String value, {required bool isZh}) {
  final text = value.trim();
  if (text.isEmpty) return null;
  final uri = Uri.tryParse(text);
  if (uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      uri.hasFragment ||
      RegExp(r'\s').hasMatch(text)) {
    return isZh
        ? '请求路径应为相对路径，例如 /chat/completions；完整地址请填写在 API 地址中'
        : 'Use a relative path, such as /chat/completions; put the full URL in API Base URL';
  }
  return null;
}

String? aiProfileError(AiProfile profile, {required bool isZh}) {
  if (profile.name.trim().isEmpty) {
    return isZh ? '提供商名称不能为空' : 'Provider name is required';
  }
  final urlError = aiHttpUrlError(profile.apiUrl, isZh: isZh);
  if (urlError != null) return urlError;
  final pathError = aiApiPathError(profile.apiPath, isZh: isZh);
  if (pathError != null) return pathError;
  if (profile.apiPath.trim().isNotEmpty &&
      Uri.parse(profile.apiUrl.trim()).hasQuery) {
    return isZh
        ? '带查询参数的完整 API 地址请将请求路径留空'
        : 'Leave the request path empty when the full API URL includes query parameters';
  }
  final proxyError = aiHttpUrlError(
    profile.proxyUrl,
    isZh: isZh,
    allowEmpty: true,
  );
  if (proxyError != null) return proxyError;
  if (profile.contextWindow <= 0 ||
      profile.maxTokens <= 0 ||
      profile.maxTokens >= profile.contextWindow) {
    return isZh
        ? '上下文与最大输出须为正整数，且最大输出须小于上下文窗口'
        : 'Context and output limits must be positive; output must be smaller than context';
  }
  if (!profile.temperature.isFinite ||
      profile.temperature < 0 ||
      profile.temperature > 2) {
    return isZh ? '温度须在 0–2 之间' : 'Temperature must be between 0 and 2';
  }
  return null;
}

/// Empty means inherit, not an invalid value silently converted to null.
String? aiOptionalTokenLimitError(String value, {required bool isZh}) {
  if (value.trim().isEmpty) return null;
  final number = int.tryParse(value.trim());
  if (number != null && number > 0) return null;
  return isZh
      ? '请输入正整数，或留空继承提供商设置'
      : 'Enter a positive whole number, or leave empty to inherit';
}

const _standardAiPaths = {'', '/chat/completions', '/messages', '/responses'};

void _setAiStandardPath(AiProfile profile, String target) {
  final current = profile.apiPath.trim();
  if (!_standardAiPaths.contains(current)) return;
  if (current.isEmpty) {
    final base = Uri.tryParse(profile.apiUrl.trim());
    if (base != null) {
      final endpoint = RegExp(r'/(chat/completions|messages|responses)/?$');
      if (endpoint.hasMatch(base.path)) {
        profile.apiUrl = base
            .replace(path: base.path.replaceFirst(endpoint, target))
            .toString();
        return;
      }
      // Empty apiPath can mean a custom full endpoint. Only append a default
      // path for an obvious API root; preserve opaque custom addresses.
      if (base.hasQuery ||
          (base.path.isNotEmpty &&
              base.path != '/' &&
              !RegExp(r'/v[0-9]+/?$').hasMatch(base.path))) {
        return;
      }
    }
  }
  profile.apiPath = target;
}

void setAiProfileProtocol(AiProfile profile, String provider) {
  profile.provider = provider;
  if (provider == 'anthropic') profile.useResponsesApi = false;
  _setAiStandardPath(
    profile,
    provider == 'anthropic'
        ? '/messages'
        : (profile.useResponsesApi ? '/responses' : '/chat/completions'),
  );
}

void setAiProfileResponsesApi(AiProfile profile, bool enabled) {
  if (profile.provider == 'anthropic') return;
  profile.useResponsesApi = enabled;
  _setAiStandardPath(profile, enabled ? '/responses' : '/chat/completions');
}

/// Model discovery uses the same base for Chat Completions and Responses.
/// Preserve versioned/custom gateway prefixes and query parameters.
Uri aiModelListUri(AiProfile profile) {
  // An explicit custom chat path does not become the discovery base.
  final uri = Uri.parse(profile.apiUrl.trim());
  var path = uri.path.replaceFirst(RegExp(r'/+$'), '');
  path = path.replaceFirst(
    RegExp(r'/(chat/completions|messages|responses)$'),
    '',
  );
  if (profile.provider == 'anthropic' && !RegExp(r'/v[0-9]+$').hasMatch(path)) {
    path = '$path/v1';
  }
  return uri.replace(path: '$path/models').removeFragment();
}

Map<String, String> aiModelListHeaders(AiProfile profile) {
  final key = profile.effectiveKeys.firstOrNull?.trim() ?? '';
  final headers = <String, String>{
    if (profile.provider == 'anthropic') ...{
      if (key.isNotEmpty) 'x-api-key': key,
      'anthropic-version': '2023-06-01',
    } else if (key.isNotEmpty)
      'Authorization': 'Bearer $key',
  };
  // Match request transport semantics: custom headers override case-insensitively.
  for (final entry in profile.customHeaders.entries) {
    headers.removeWhere(
      (name, _) => name.toLowerCase() == entry.key.toLowerCase(),
    );
    headers[entry.key] = entry.value;
  }
  return headers;
}

/// Fail on malformed lines instead of silently deleting existing custom headers.
Map<String, String> parseAiCustomHeaders(String text, {required bool isZh}) {
  final result = <String, String>{};
  final names = <String>{};
  final lines = text.split('\n');
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index].trim();
    if (line.isEmpty) continue;
    final colon = line.indexOf(':');
    final name = colon < 0 ? '' : line.substring(0, colon).trim();
    final value = colon < 0 ? '' : line.substring(colon + 1).trim();
    if (colon <= 0 ||
        !RegExp(r"^[!#$%&'*+.^_`|~0-9a-zA-Z-]+$").hasMatch(name) ||
        RegExp(r'[\x00-\x08\x0a-\x1f\x7f]').hasMatch(value) ||
        !names.add(name.toLowerCase())) {
      throw FormatException(
        isZh
            ? '第 ${index + 1} 行无效或名称重复，请使用 Header-Name: value'
            : 'Line ${index + 1} is invalid or duplicated; use Header-Name: value',
      );
    }
    result[name] = value;
  }
  return result;
}
