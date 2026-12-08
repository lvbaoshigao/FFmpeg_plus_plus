import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import 'bounded_data.dart';
import 'diagnostic_trace.dart';

Future<http.Response> _requestMetadata(
  Uri uri, {
  Map<String, String>? headers,
  Duration timeout = const Duration(seconds: 15),
  int maxBytes = 2 * 1024 * 1024,
  http.Client? client,
}) async {
  final transport = client ?? http.Client();
  try {
    return await (() async {
      final request = http.Request('GET', uri);
      if (headers != null) request.headers.addAll(headers);
      final response = await transport.send(request);
      final bytes = await readBoundedStream(
        response.stream.timeout(timeout),
        maxBytes: maxBytes,
      );
      return http.Response.bytes(
        bytes,
        response.statusCode,
        headers: response.headers,
        request: response.request,
        isRedirect: response.isRedirect,
        persistentConnection: response.persistentConnection,
        reasonPhrase: response.reasonPhrase,
      );
    })().timeout(timeout);
  } finally {
    // Timeout does not cancel IO. Close owned transports; injected clients
    // belong to the caller (for example a shared client or a test fake).
    if (client == null) transport.close();
  }
}

const _currentVersion = '6.0.0-beta3';

const _lanzouUrls = {
  'windows': 'https://wwbrq.lanzouv.com/b002w12goj',
  'linux': 'https://wwbrq.lanzouv.com/b002w12gpa',
  'linux_arm64': 'https://wwbrq.lanzouv.com/b002w12gqb',
  'macos_arm64': 'https://wwbrq.lanzouv.com/b002w17vte',
  'android': 'https://wwbrq.lanzouv.com/b002w51tof',
};

const _lanzouPasswords = {
  'windows': '88te',
  'linux': '4zlx',
  'linux_arm64': 'fnk0',
  'macos_arm64': '26qb',
  'android': 'davc',
};

const _githubRepo = 'lvbaoshigao/FFmpeg_plus_plus';

final _s = Platform.pathSeparator;

String _dataDir() {
  if (Platform.isWindows) {
    return '${Platform.environment['APPDATA'] ?? Directory.systemTemp.path}${_s}FFmpeg++';
  }
  if (Platform.isMacOS) {
    return '${Platform.environment['HOME'] ?? '/tmp'}/Library/Application Support/FFmpeg++';
  }
  final base =
      Platform.environment['XDG_DATA_HOME'] ??
      '${Platform.environment['HOME'] ?? '/tmp'}$_s.local${_s}share';
  return '$base${_s}FFmpeg++';
}

String get _versionCachePath => '${_dataDir()}${_s}update_version.txt';

class UpdateResult {
  final String? remoteVersion;
  final String? releaseNotes;
  final String? downloadUrl;
  final String? releaseUrl;
  final String? password;
  final String? error;
  final bool releaseNotesError;
  final UpdateSource source;

  /// 安装包的期望 SHA-256（取自 release 资产里的 `<asset>.sha256`）。
  /// 为空表示发布方未提供校验文件，此时无法校验完整性（H-4）。
  final String? downloadSha256;
  UpdateResult({
    this.remoteVersion,
    this.releaseNotes,
    this.downloadUrl,
    this.releaseUrl,
    this.password,
    this.error,
    this.releaseNotesError = false,
    this.source = UpdateSource.github,
    this.downloadSha256,
  });
  bool get hasUpdate =>
      remoteVersion != null &&
      compareVersions(remoteVersion!, _currentVersion) > 0;
}

/// 下载结果。
///
/// 旧的 [downloadUpdate] 直接返回路径字符串（调用方已在使用），为了不破坏
/// 编译与既有语义，保留其签名；需要「是否做过完整性校验」的调用方改用
/// [downloadUpdateWithResult] 拿本对象。
class DownloadResult {
  /// 落盘后的完整路径。
  final String path;

  /// 是否完成密码学完整性校验（发布方 SHA-256 与实际文件一致）。
  ///
  /// 发布方未提供 `.sha256` 时为 false —— 此时文件只通过了基础校验
  /// （非空 + 扩展名与本平台匹配，见 [warnings]）。false 不等于文件损坏，
  /// UI 应据此提示「未做完整性校验」，而不是静默安装。
  final bool verified;

  /// 下载过程中记录的非致命告警（例如服务端未返回 Content-Length）。
  final List<String> warnings;

  /// 实际写入的字节数。
  final int bytes;

  /// 默认 verified=false：拿不到校验结论时一律按「未校验」对待，
  /// 避免新增字段时漏传导致误报「已验证」。
  const DownloadResult({
    required this.path,
    this.verified = false,
    this.warnings = const <String>[],
    this.bytes = 0,
  });
}

enum UpdateSource { lanzou, github }

/// User-facing source preference. Automatic preserves the language-aware fallback.
enum UpdateSourceChoice {
  automatic,
  github,
  lanzou;

  static UpdateSourceChoice parse(String? value) => values.firstWhere(
    (choice) => choice.name == value,
    orElse: () => UpdateSourceChoice.automatic,
  );
}

/// Semantic version precedence, ignoring build metadata. Historical beta3 / rc2
/// tags are compared as beta.3 / rc.2 so beta10 follows beta9.
int compareVersions(String a, String b) {
  final left = _ReleaseVersion.parse(a);
  final right = _ReleaseVersion.parse(b);
  if (left == null) return right == null ? 0 : -1;
  if (right == null) return 1;
  return left.compareTo(right);
}

class _ReleaseVersion implements Comparable<_ReleaseVersion> {
  const _ReleaseVersion(this.core, this.prerelease);

  final List<String> core;
  final List<String> prerelease;
  bool get isPrerelease => prerelease.isNotEmpty;

  static _ReleaseVersion? parse(String value) {
    final match = RegExp(
      r'^[vV]?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)'
      r'(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?'
      r'(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$',
    ).firstMatch(value.trim());
    if (match == null) return null;
    var pre = match.group(4)?.split('.') ?? <String>[];
    if (pre.any(
      (part) =>
          RegExp(r'^\d+$').hasMatch(part) &&
          part.length > 1 &&
          part.startsWith('0'),
    )) {
      return null;
    }
    if (pre.length == 1) {
      final legacy = RegExp(r'^(alpha|beta|rc)(\d+)$').firstMatch(pre.single);
      if (legacy != null) {
        pre = [
          legacy.group(1)!,
          legacy.group(2)!.replaceFirst(RegExp(r'^0+(?=\d)'), ''),
        ];
      }
    }
    return _ReleaseVersion([for (var i = 1; i <= 3; i++) match.group(i)!], pre);
  }

  static int _compareNumeric(String left, String right) {
    final length = left.length.compareTo(right.length);
    return length != 0 ? length : left.compareTo(right);
  }

  @override
  int compareTo(_ReleaseVersion other) {
    for (var i = 0; i < core.length; i++) {
      final comparison = _compareNumeric(core[i], other.core[i]);
      if (comparison != 0) return comparison;
    }
    if (!isPrerelease || !other.isPrerelease) {
      return isPrerelease == other.isPrerelease ? 0 : (isPrerelease ? -1 : 1);
    }
    for (var i = 0; i < prerelease.length && i < other.prerelease.length; i++) {
      final left = prerelease[i];
      final right = other.prerelease[i];
      final leftNumeric = RegExp(r'^\d+$').hasMatch(left);
      final rightNumeric = RegExp(r'^\d+$').hasMatch(right);
      final int comparison;
      if (leftNumeric && rightNumeric) {
        comparison = _compareNumeric(left, right);
      } else if (leftNumeric || rightNumeric) {
        comparison = leftNumeric ? -1 : 1;
      } else {
        comparison = left.compareTo(right);
      }
      if (comparison != 0) return comparison;
    }
    return prerelease.length.compareTo(other.prerelease.length);
  }
}

String get currentVersion => _currentVersion;

Future<UpdateResult> checkForUpdate({
  required bool preferLanzou,
  UpdateSourceChoice source = UpdateSourceChoice.automatic,
  bool receiveBetaUpdates = false,
  http.Client? client,
  DiagnosticTrace? trace,
}) async {
  final span = trace?.begin(
    'update.check',
    details: {
      'preference': source.name,
      'preferLanzou': preferLanzou,
      'receiveBetaUpdates': receiveBetaUpdates,
    },
  );
  try {
    final result = await _checkForUpdate(
      preferLanzou: preferLanzou,
      source: source,
      receiveBetaUpdates: receiveBetaUpdates,
      client: client,
    );
    span?.finish(
      success: result.error == null,
      details: {
        'source': result.source.name,
        'hasUpdate': result.hasUpdate,
        'releaseNotesError': result.releaseNotesError,
        'hasChecksum': result.downloadSha256 != null,
      },
    );
    return result;
  } catch (error) {
    span?.finish(success: false, error: error);
    rethrow;
  }
}

Future<UpdateResult> _checkForUpdate({
  required bool preferLanzou,
  required UpdateSourceChoice source,
  required bool receiveBetaUpdates,
  http.Client? client,
}) async {
  // Both providers use the same subscription. Fetch GitHub once, including when
  // it only supplies release notes for the selected Lanzou version.
  final githubFuture = _fetchGithubReleases(client: client);
  if (source == UpdateSourceChoice.github ||
      (source == UpdateSourceChoice.automatic && !preferLanzou)) {
    final github = await githubFuture;
    final result = await github.latest(receiveBetaUpdates, client: client);
    if (source == UpdateSourceChoice.github || result.error == null) {
      return result;
    }
    return _withLanzouNotes(
      await _checkLanzou(
        receiveBetaUpdates: receiveBetaUpdates,
        client: client,
      ),
      github,
      receiveBetaUpdates,
    );
  }

  final lanzou = await _checkLanzou(
    receiveBetaUpdates: receiveBetaUpdates,
    client: client,
  );
  final github = await githubFuture;
  final result = _withLanzouNotes(lanzou, github, receiveBetaUpdates);
  if (source == UpdateSourceChoice.lanzou || result.error == null) {
    return result;
  }
  return github.latest(receiveBetaUpdates, client: client);
}

UpdateResult _withLanzouNotes(
  UpdateResult lanzou,
  _GithubReleases github,
  bool receiveBetaUpdates,
) {
  if (lanzou.error != null) return lanzou;
  final release = github.matching(lanzou.remoteVersion!);
  if (!receiveBetaUpdates && release?.isPrerelease == true) {
    return UpdateResult(
      error: 'no_eligible_release',
      source: UpdateSource.lanzou,
    );
  }
  return UpdateResult(
    remoteVersion: lanzou.remoteVersion,
    releaseNotes: release?.notes,
    downloadUrl: lanzou.downloadUrl,
    releaseUrl: lanzou.releaseUrl,
    password: lanzou.password,
    source: UpdateSource.lanzou,
    releaseNotesError: github.error != null || release == null,
  );
}

Future<UpdateResult> _checkLanzou({
  required bool receiveBetaUpdates,
  http.Client? client,
}) async {
  try {
    final key = _platformKey();
    final url = _lanzouUrls[key];
    if (url == null) {
      return UpdateResult(error: '该平台暂未提供更新包', source: UpdateSource.lanzou);
    }
    final response = await _requestMetadata(
      Uri.parse(url),
      timeout: const Duration(seconds: 10),
      client: client,
    );
    if (response.statusCode != 200) {
      return UpdateResult(
        error: 'http_${response.statusCode}',
        source: UpdateSource.lanzou,
      );
    }
    final match = RegExp(
      r'''<span\b[^>]*\bid\s*=\s*["']filename["'][^>]*>([^<]+)</span>''',
      caseSensitive: false,
    ).firstMatch(response.body);
    final raw = match?.group(1)?.trim();
    // This is the version advertised by the platform's folder. Never relabel
    // its download with the version selected from the GitHub release list.
    final tag = raw == null
        ? null
        : RegExp(
            r'[vV]?\d+\.\d+\.\d+(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?'
            r'(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?',
          ).firstMatch(raw)?.group(0);
    final version = tag == null ? null : _ReleaseVersion.parse(tag);
    if (version == null) {
      return UpdateResult(error: 'parse_failed', source: UpdateSource.lanzou);
    }
    if (!receiveBetaUpdates && version.isPrerelease) {
      return UpdateResult(
        error: 'no_eligible_release',
        source: UpdateSource.lanzou,
      );
    }
    return UpdateResult(
      remoteVersion: tag,
      downloadUrl: url,
      releaseUrl: url,
      password: _lanzouPasswords[key],
      source: UpdateSource.lanzou,
    );
  } catch (error) {
    return UpdateResult(error: error.toString(), source: UpdateSource.lanzou);
  }
}

class _GithubRelease {
  const _GithubRelease(
    this.tag,
    this.version,
    this.isPrerelease,
    this.notes,
    this.releaseUrl,
    this.assets,
  );

  final String tag;
  final _ReleaseVersion version;
  final bool isPrerelease;
  final String notes;
  final String releaseUrl;
  final List<Map<String, dynamic>> assets;

  Future<UpdateResult> result({http.Client? client}) async {
    String? assetUrl;
    String? checksumUrl;
    final suffix = _assetSuffix();
    for (final asset in assets) {
      final name = asset['name'];
      if (name is! String || !name.endsWith(suffix)) continue;
      assetUrl = _httpsUrl(asset['browser_download_url']);
      if (assetUrl == null) continue;
      for (final sidecar in assets) {
        if (sidecar['name'] == '$name.sha256') {
          checksumUrl = _httpsUrl(sidecar['browser_download_url']);
          break;
        }
      }
      break;
    }
    return UpdateResult(
      remoteVersion: tag,
      releaseNotes: notes,
      downloadUrl: assetUrl,
      releaseUrl: releaseUrl,
      downloadSha256: checksumUrl == null
          ? null
          : await _fetchSha256(checksumUrl, client: client),
      source: UpdateSource.github,
    );
  }
}

class _GithubReleases {
  const _GithubReleases(this.releases, {this.error});
  final List<_GithubRelease> releases;
  final String? error;

  _GithubRelease? matching(String tag) {
    final version = _ReleaseVersion.parse(tag);
    if (version == null) return null;
    for (final release in releases) {
      if (release.version.compareTo(version) == 0) return release;
    }
    return null;
  }

  Future<UpdateResult> latest(
    bool receiveBetaUpdates, {
    http.Client? client,
  }) async {
    if (error != null) {
      return UpdateResult(error: error, source: UpdateSource.github);
    }
    for (final release in releases) {
      if (receiveBetaUpdates || !release.isPrerelease) {
        return release.result(client: client);
      }
    }
    return UpdateResult(source: UpdateSource.github);
  }
}

String? _httpsUrl(Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value);
  return uri?.scheme == 'https' && uri!.host.isNotEmpty ? uri.toString() : null;
}

Future<_GithubReleases> _fetchGithubReleases({http.Client? client}) async {
  try {
    final releases = <_GithubRelease>[];
    var uri = Uri.https('api.github.com', '/repos/$_githubRepo/releases', {
      'per_page': '100',
      'page': '1',
    });
    // Follow the API's next page rather than treating the newest publication as
    // the newest version. Keep a finite metadata budget for malformed feeds.
    for (var page = 0; page < 5; page++) {
      final response = await _requestMetadata(
        uri,
        headers: {'Accept': 'application/vnd.github+json'},
        client: client,
      );
      if (response.statusCode != 200) {
        return _GithubReleases(const [], error: 'http_${response.statusCode}');
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! List) {
        return const _GithubReleases([], error: 'parse_failed');
      }
      for (final item in data.whereType<Map<String, dynamic>>()) {
        if (item['draft'] == true) continue;
        final tag = item['tag_name'];
        final version = tag is String ? _ReleaseVersion.parse(tag) : null;
        if (version == null) continue;
        releases.add(
          _GithubRelease(
            tag as String,
            version,
            item['prerelease'] == true || version.isPrerelease,
            item['body'] is String ? item['body'] as String : '',
            _httpsUrl(item['html_url']) ??
                'https://github.com/$_githubRepo/releases/tag/${Uri.encodeComponent(tag)}',
            (item['assets'] is List ? item['assets'] as List : const [])
                .whereType<Map<String, dynamic>>()
                .toList(),
          ),
        );
      }
      final next = RegExp(r'<([^>]+)>;\s*rel="next"')
          .firstMatch(response.headers['link'] ?? '')
          ?.group(1);
      if (next == null) {
        releases.sort((a, b) => b.version.compareTo(a.version));
        return _GithubReleases(releases);
      }
      final nextUri = Uri.tryParse(next);
      if (nextUri == null ||
          nextUri.scheme != 'https' ||
          nextUri.host != uri.host ||
          nextUri.path != uri.path) {
        return const _GithubReleases([], error: 'invalid_release_page');
      }
      uri = nextUri;
    }
    return const _GithubReleases([], error: 'release_page_limit');
  } catch (error) {
    return _GithubReleases(const [], error: error.toString());
  }
}

/// 取回 `.sha256` 文件并解析出十六进制摘要。
/// 兼容 `"<hash>"`、`"<hash>  <filename>"`（sha256sum 格式）两种写法。
Future<String?> _fetchSha256(String url, {http.Client? client}) async {
  try {
    final uri = Uri.parse(url);
    if (uri.scheme != 'https') return null;
    final resp = await _requestMetadata(
      uri,
      maxBytes: 64 * 1024,
      client: client,
    );
    if (resp.statusCode != 200) return null;
    final m = RegExp(r'\b([0-9a-fA-F]{64})\b').firstMatch(resp.body);
    return m?.group(1)?.toLowerCase();
  } catch (_) {
    return null;
  }
}

String _platformKey() {
  if (Platform.isAndroid) return 'android';
  if (Platform.isWindows) return 'windows';
  if (Platform.isMacOS) return _isArm64() ? 'macos_arm64' : 'macos_x64';
  return _isArm64() ? 'linux_arm64' : 'linux';
}

String _assetSuffix() {
  if (Platform.isAndroid) return '.apk';
  if (Platform.isWindows) return '_setup.exe';
  if (Platform.isMacOS) return '.dmg';
  if (_isArm64()) return '_arm64.deb';
  return '_amd64.deb';
}

bool _isArm64() {
  // 缓存结果，避免每次检查更新时阻塞 UI 线程
  if (_arm64Cache != null) return _arm64Cache!;
  if (Platform.isWindows) {
    _arm64Cache = false;
    return false;
  }
  try {
    final result = Process.runSync('uname', ['-m']);
    final arch = result.stdout.toString().trim();
    _arm64Cache = arch == 'aarch64' || arch == 'arm64';
  } catch (_) {
    _arm64Cache = false;
  }
  return _arm64Cache!;
}

bool? _arm64Cache;

/// [FIX M-5] 净化下载文件名，避免 Windows 保留名 / 结尾点空格 / 非法字符
/// 导致文件被系统裁剪或写入失败：
/// - 去掉结尾的 '.' 与空格（Windows 会静默裁剪）；
/// - 过滤非法字符 < > : " / \ | ? * ；
/// - 基名（不含扩展名）命中保留名（CON/PRN/AUX/NUL/COM1-9/LPT1-9）时加前缀 '_'。
/// 正常文件名原样保留；空 / 路径段（含 '/' '\' / '.' '..'）退回到固定名。
String _safeDownloadName(String rawName) {
  if (rawName.isEmpty ||
      rawName == '.' ||
      rawName == '..' ||
      rawName.contains('/') ||
      rawName.contains(r'\')) {
    return 'update.download';
  }
  var name = rawName.replaceAll(RegExp(r'[. ]+$'), '');
  name = name.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
  if (name.isEmpty) return 'update.download';
  final dot = name.lastIndexOf('.');
  final base = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  final reserved = RegExp(
    r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$',
    caseSensitive: false,
  );
  final safeBase = reserved.hasMatch(base) ? '_$base' : base;
  return '$safeBase$ext';
}

/// 下载更新包，只返回落盘路径（旧签名，保持既有调用方不变）。
///
/// 需要「是否做过完整性校验」的调用方请用 [downloadUpdateWithResult]；
/// 本函数等价于取 `.path`，校验失败同样抛异常。
Future<String> downloadUpdate(
  String url, {
  void Function(int received, int total)? onProgress,
  String? expectedSha256,
  DiagnosticTrace? trace,
}) async {
  final result = await downloadUpdateWithResult(
    url,
    onProgress: onProgress,
    expectedSha256: expectedSha256,
    trace: trace,
  );
  return result.path;
}

/// 下载更新包并返回带校验信息的结果对象。
///
/// 安全约束（H-4）：
/// - 只接受 https：明文 http 可被中间人替换安装包，直接拒绝。
/// - 提供 [expectedSha256] 时必须比对，不一致立即删除并报错；匹配时
///   [DownloadResult.verified] == true。
/// - 【本次修复】未提供 [expectedSha256]（发布方没传 .sha256）时，不再
///   「下载完直接交给安装器」：至少做基础校验 —— 文件非空 + 扩展名与本平台
///   匹配（.deb/.AppImage | .exe | .dmg | .apk）。不通过就删文件并抛错，
///   通过则 verified=false，并在 warnings 里说明「只做了基础校验」，
///   由 UI 提示用户，而不是让用户以为已经校验过。
/// - 服务端没返回 Content-Length（total == -1）时无法校验长度：记录告警后
///   按实际收到的字节继续（不直接失败），由 SHA-256 或基础校验兜底。
Future<DownloadResult> downloadUpdateWithResult(
  String url, {
  void Function(int received, int total)? onProgress,
  String? expectedSha256,
  DiagnosticTrace? trace,
}) async {
  final span = trace?.begin(
    'update.download',
    details: {'checksumProvided': expectedSha256?.trim().isNotEmpty == true},
  );
  try {
    final result = await _downloadUpdateWithResult(
      url,
      onProgress: onProgress,
      expectedSha256: expectedSha256,
      span: span,
    );
    span?.finish(
      success: true,
      details: {
        'byteCount': result.bytes,
        'verified': result.verified,
        'warningCount': result.warnings.length,
      },
    );
    return result;
  } catch (error) {
    span?.finish(success: false, error: error, details: {'phase': 'prepare'});
    rethrow;
  }
}

Future<DownloadResult> _downloadUpdateWithResult(
  String url, {
  void Function(int received, int total)? onProgress,
  String? expectedSha256,
  DiagnosticSpan? span,
}) async {
  final Uri uri;
  try {
    uri = Uri.parse(url);
    // 明文 http 一律拒绝：更新包会被以应用（Linux 下甚至提权）身份执行
    if (uri.scheme != 'https') {
      throw Exception('拒绝下载：更新包必须使用 https（当前 ${uri.scheme}）');
    }
  } catch (error) {
    span?.finish(
      success: false,
      error: error,
      details: {'phase': 'validate_url'},
    );
    rethrow;
  }
  final dir = Directory('${_dataDir()}${_s}update');
  if (!dir.existsSync()) dir.createSync(recursive: true);

  // pathSegments.last 可能是空串或 ".."（URL 以 / 结尾、或含相对段），
  // 直接拼进路径会写到 update/ 之外；这里做净化并退回一个固定名字。
  final rawName = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
  final fileName = _safeDownloadName(rawName);
  // Each result must keep the exact bytes it verified, even when a retry or
  // concurrent download has the same filename. Cleanup owns only this directory.
  final downloadDirectory = dir.createTempSync('download-');
  final savePath = '${downloadDirectory.path}$_s$fileName';

  final warnings = <String>[];
  var verified = false;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  final file = File(savePath);
  IOSink? sink;
  var received = 0;
  try {
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 20));
    request.followRedirects = true;
    request.maxRedirects = 10;
    final response = await request.close().timeout(const Duration(seconds: 30));
    span?.record(
      'update.download.response',
      details: {
        'httpStatus': response.statusCode,
        'contentLength': response.contentLength,
        'redirects': response.redirects.length,
      },
    );

    // 原先不看状态码：404/403 返回的 HTML 错误页会被当成安装包存下来，
    // 然后 installAndRestart 直接执行它。
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('下载失败：HTTP ${response.statusCode}');
    }

    final total = response.contentLength;
    // contentLength 为 -1 表示服务端没给长度（chunked 传输），此时无法用
    // 「收到字节数 == 声明长度」判断完整性：只记录告警，不中断下载。
    if (total < 0) {
      _warn(warnings, '服务端未返回 Content-Length，无法校验下载长度（已按实际收到的字节数继续）');
    }
    sink = file.openWrite();
    var progressBucket = -1;
    await sink.addStream(
      response.timeout(const Duration(seconds: 30)).map((chunk) {
        received += chunk.length;
        if (span?.enabled == true && total > 0) {
          final bucket = (received * 10 ~/ total).clamp(0, 10);
          if (bucket != progressBucket) {
            progressBucket = bucket;
            span?.record(
              'update.download.progress',
              details: {'receivedBytes': received, 'totalBytes': total},
            );
          }
        }
        onProgress?.call(received, total);
        return chunk;
      }),
    );
    await sink.flush();
    await sink.close();
    sink = null;

    if (total > 0 && received != total) {
      throw Exception('下载不完整：$received / $total 字节');
    }

    // 哈希校验：提供期望值时必须一致，否则视为被篡改/损坏（供应链/中间人）
    if (expectedSha256 != null && expectedSha256.trim().isNotEmpty) {
      final expected = expectedSha256.trim().toLowerCase();
      final actual = (await sha256.bind(file.openRead()).first).toString();
      if (actual != expected) {
        throw Exception('安装包校验失败：SHA-256 不匹配（期望 $expected，实际 $actual）');
      }
      verified = true;
    } else {
      // 没有发布方哈希时的兜底：至少确认这是「给本平台的、非空的安装包」，
      // 而不是 404 错误页、其他平台的包或 0 字节的半截文件。
      _checkBasicPackage(bytes: received, fileName: fileName);
      _warn(warnings, '发布方未提供 SHA-256，仅完成基础校验（非空 + 扩展名/平台匹配），未做完整性强校验');
    }
  } catch (error) {
    span?.finish(
      success: false,
      error: error,
      details: {'phase': 'download_or_verify', 'receivedBytes': received},
    );
    // 失败时清掉半截文件，避免下次被误当成有效安装包执行
    if (sink != null) {
      try {
        await sink.close();
      } catch (_) {}
    }
    if (downloadDirectory.existsSync()) {
      try {
        downloadDirectory.deleteSync(recursive: true);
      } catch (_) {}
    }
    rethrow;
  } finally {
    // Future timeouts do not cancel IO. This download owns the transport,
    // including a request still waiting for headers or an unread error body.
    client.close(force: true);
  }
  return DownloadResult(
    path: savePath,
    verified: verified,
    warnings: warnings,
    bytes: received,
  );
}

/// 当前平台允许的安装包扩展名（小写、带点）。
Set<String> _allowedPackageExtensions() {
  if (Platform.isWindows) return const <String>{'.exe'};
  if (Platform.isMacOS) return const <String>{'.dmg'};
  if (Platform.isAndroid) return const <String>{'.apk'};
  // Linux：发行包是 .deb；同时接受 .AppImage（需用户自行运行，
  // installAndRestart 的 dpkg 分支只对 .deb 有效）。
  return const <String>{'.deb', '.appimage'};
}

/// 取文件名的扩展名（小写、带点）；没有扩展名返回空串。
String _packageExtension(String fileName) {
  final dot = fileName.lastIndexOf('.');
  return dot > 0 ? fileName.substring(dot).toLowerCase() : '';
}

/// 缺 SHA-256 时的基础校验：文件非空 + 扩展名与本平台匹配。
/// 不通过直接抛异常（调用方会删掉该文件，不会交给安装器执行）。
void _checkBasicPackage({required int bytes, required String fileName}) {
  if (bytes <= 0) {
    throw Exception('安装包校验失败：文件为空（0 字节），可能下载被中断或被服务端拒绝');
  }
  final ext = _packageExtension(fileName);
  final allowed = _allowedPackageExtensions();
  if (!allowed.contains(ext)) {
    throw Exception(
      '安装包校验失败：扩展名 "${ext.isEmpty ? '(无)' : ext}" '
      '与当前平台（${Platform.operatingSystem}）不匹配，'
      '期望 ${allowed.join(' / ')}',
    );
  }
}

/// 记录一条非致命告警：进 warnings 供 UI 展示，同时写日志便于排查。
void _warn(List<String> warnings, String message) {
  warnings.add(message);
  debugPrint('[UpdateService] $message');
}

Future<void> installAndRestart(String filePath) async {
  // Write version cache before install — on next launch, app detects the update
  await writeVersionCache(_currentVersion);

  if (Platform.isWindows) {
    await Process.start(filePath, [], mode: ProcessStartMode.detached);
    await Future.delayed(const Duration(milliseconds: 500));
    exit(0);
  } else if (Platform.isMacOS) {
    await Process.start('open', [filePath], mode: ProcessStartMode.detached);
    await Future.delayed(const Duration(milliseconds: 500));
    exit(0);
  } else {
    // Linux: pkexec for GUI password prompt, then restart
    final exe = Platform.resolvedExecutable;
    await Process.start('bash', [
      '-c',
      'sleep 1 && pkexec dpkg -i "\$0" ; nohup "\$1" &>/dev/null &',
      filePath,
      exe,
    ], mode: ProcessStartMode.detached);
    await Future.delayed(const Duration(milliseconds: 500));
    exit(0);
  }
}

Future<void> writeVersionCache(String version) async {
  try {
    final dir = Directory(_dataDir());
    if (!dir.existsSync()) dir.createSync(recursive: true);
    File(_versionCachePath).writeAsStringSync(version);
  } catch (_) {}
}

/// Called at startup. Returns:
/// - 'updated' if cache version < current (just updated)
/// - 'downgraded' if cache version > current (downgraded, silent)
/// - null if no cache or same version
Future<String?> checkPostUpdateStatus() async {
  try {
    final file = File(_versionCachePath);
    if (!file.existsSync()) {
      await writeVersionCache(_currentVersion);
      return null;
    }
    final cached = file.readAsStringSync().trim();
    if (cached.isEmpty) {
      await writeVersionCache(_currentVersion);
      return null;
    }
    final cmp = compareVersions(_currentVersion, cached);
    if (cmp > 0) {
      await writeVersionCache(_currentVersion);
      return 'updated';
    } else if (cmp < 0) {
      await writeVersionCache(_currentVersion);
      return 'downgraded';
    }
    return null;
  } catch (_) {
    return null;
  }
}
