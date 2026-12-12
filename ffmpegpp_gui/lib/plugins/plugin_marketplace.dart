import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'plugin_contributions.dart';
import 'plugin_icon_pack.dart';
import 'plugin_manager.dart';
import 'plugin_manifest.dart';
import 'plugin_node_catalog.dart';
import 'plugin_storage.dart' as storage;

const defaultPluginRepositoryUrl = 'https://github.com/lvbaoshigao/FPP_Plugin';
const _maxJsonBytes = 8 * 1024 * 1024;
const _maxCacheBytes = 24 * 1024 * 1024;
const _requestTimeout = Duration(seconds: 30);

/// A repository homepage on GitHub, or an HTTPS descriptor ending in repo.json.
class PluginRepositorySource {
  factory PluginRepositorySource(String location, {String ref = 'main'}) {
    final uri = _httpsUri(location.trim());
    String canonical;
    if (uri.host.toLowerCase() == 'github.com') {
      final path = uri.path
          .replaceFirst(RegExp(r'/+$'), '')
          .replaceFirst(RegExp(r'\.git$', caseSensitive: false), '');
      if (uri.hasQuery ||
          !RegExp(r'^/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(path)) {
        _bad('Use a GitHub repository homepage, not a file or page URL.');
      }
      canonical = 'https://github.com${path.toLowerCase()}';
      if (canonical.toLowerCase() == defaultPluginRepositoryUrl.toLowerCase()) {
        canonical = defaultPluginRepositoryUrl;
      }
    } else {
      if (uri.hasQuery || !uri.path.endsWith('/repo.json')) {
        _bad('A custom source must be an HTTPS repo.json URL.');
      }
      canonical = uri
          .replace(host: uri.host.toLowerCase(), port: 443)
          .toString();
    }
    if (ref.isEmpty ||
        ref.length > 200 ||
        !RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_./-]*$').hasMatch(ref) ||
        ref
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..') ||
        ref.contains('..') ||
        ref.endsWith('.') ||
        ref.endsWith('.lock')) {
      _bad('Invalid repository branch or commit.');
    }
    return PluginRepositorySource._(canonical, ref);
  }

  const PluginRepositorySource._(this.location, this.ref);
  final String location;
  final String ref;
  String get key => '$location@$ref';
  String get cacheKey => sha256.convert(utf8.encode(key)).toString();
  bool get isDefault => location == defaultPluginRepositoryUrl && ref == 'main';

  Map<String, dynamic> toJson() => {'location': location, 'ref': ref};
  factory PluginRepositorySource.fromJson(Map<String, dynamic> json) {
    _fields(json, {'location'}, {'ref'}, 'source');
    return PluginRepositorySource(
      _text(json['location'], 'source.location', 2048),
      ref: json.containsKey('ref')
          ? _text(json['ref'], 'source.ref', 200)
          : 'main',
    );
  }

  String? get _githubPath {
    final uri = Uri.parse(location);
    return uri.host == 'github.com' ? uri.path.substring(1) : null;
  }
}

/// Marketplace v1 metadata is distinct from the package manifest.
class PluginMarketModule {
  PluginMarketModule._({
    required this.id,
    required this.name,
    required this.summary,
    required this.author,
    required this.version,
    required this.license,
    required this.apiVersion,
    required this.appVersion,
    required this.tags,
    required this.sourceRepo,
    required this.sourceCommit,
    required this.sourcePath,
    this.authorUrl,
    this.homepage,
    this.issues,
  });

  factory PluginMarketModule.fromJson(Map<String, dynamic> json) {
    _fields(
      json,
      {
        'schema_version',
        'id',
        'name',
        'summary',
        'author',
        'version',
        'license',
        'api_version',
        'app_version',
        'tags',
        'source',
      },
      {'homepage', 'issues', 'submodule'},
      'module',
    );
    _schemaVersion(json['schema_version']);
    final id = _identifier(json['id'], module: true);
    final author = _object(json['author'], 'author');
    _fields(author, {'name'}, {'url'}, 'author');
    final source = _object(json['source'], 'module.source');
    _fields(source, {'repo', 'commit', 'path'}, {}, 'module.source');
    final version = _text(json['version'], 'version', 128);
    PluginVersion.parse(version);
    final appVersion = _text(json['app_version'], 'app_version', 256);
    PluginVersionConstraint.parse(appVersion);
    final api = json['api_version'];
    if (api is! int || api < 1) _bad('api_version must be a positive integer.');
    final commit = _text(source['commit'], 'source.commit', 64);
    if (!RegExp(r'^(?:[0-9a-f]{40}|[0-9a-f]{64})$').hasMatch(commit)) {
      _bad('source.commit must be a complete lowercase Git commit hash.');
    }
    final path = _text(source['path'], 'source.path', 240);
    _sourcePath(path);
    final tags = _array(json['tags'], 'tags', 10).map((value) {
      final tag = _text(value, 'tag', 32);
      if (!RegExp(r'^[a-z][a-z0-9-]*$').hasMatch(tag)) _bad('Invalid tag.');
      return tag;
    }).toList();
    if (tags.toSet().length != tags.length) _bad('Duplicate tags.');
    if (json.containsKey('submodule') && json['submodule'] != 'modules/$id') {
      _bad('submodule must equal modules/<id>.');
    }
    return PluginMarketModule._(
      id: id,
      name: _text(json['name'], 'name', 120),
      summary: _text(json['summary'], 'summary', 500),
      author: _text(author['name'], 'author.name', 120),
      authorUrl: author.containsKey('url')
          ? _httpsUri(_text(author['url'], 'author.url', 2048))
          : null,
      version: version,
      license: _text(json['license'], 'license', 128),
      apiVersion: api,
      appVersion: appVersion,
      tags: List.unmodifiable(tags),
      sourceRepo: _httpsUri(
        _text(source['repo'], 'source.repo', 2048),
        git: true,
      ),
      sourceCommit: commit,
      sourcePath: path,
      homepage: json.containsKey('homepage')
          ? _httpsUri(_text(json['homepage'], 'homepage', 2048))
          : null,
      issues: json.containsKey('issues')
          ? _httpsUri(_text(json['issues'], 'issues', 2048))
          : null,
    );
  }

  final String id, name, summary, author, version, license, appVersion;
  final int apiVersion;
  final List<String> tags;
  final Uri sourceRepo;
  final String sourceCommit, sourcePath;
  final Uri? authorUrl, homepage, issues;

  bool compatibleWith(String hostVersion) =>
      apiVersion == PluginManifest.currentApiVersion &&
      PluginVersionConstraint.parse(appVersion).matches(hostVersion);
}

class PluginRepositoryCatalog {
  PluginRepositoryCatalog({
    required this.source,
    required this.id,
    required this.name,
    required this.description,
    required List<PluginMarketModule> modules,
    this.fromCache = false,
    this.error,
    this.fetchedAt,
  }) : modules = List.unmodifiable(modules);

  final PluginRepositorySource source;
  final String id, name, description;
  final List<PluginMarketModule> modules;
  final bool fromCache;
  final String? error;
  final DateTime? fetchedAt;
}

class PluginMarketplaceException implements Exception {
  const PluginMarketplaceException(this.message, {this.code = 'marketplace'});
  final String message;
  final String code;
  @override
  String toString() => message;
}

/// No code is executed here. Returned bytes still go through the host installer.
class PluginMarketplace {
  PluginMarketplace({http.Client? client, this.cacheDirectory})
    : _client = client ?? http.Client();

  final http.Client _client;
  final Directory? cacheDirectory;
  final Map<String, _CatalogCache> _cache = {};
  final Map<String, Future<PluginRepositoryCatalog>> _loads = {};
  final Set<Completer<void>> _aborters = {};
  bool _disposed = false;

  Future<PluginRepositoryCatalog> loadSource(
    PluginRepositorySource source, {
    String? token,
  }) {
    _checkAlive();
    if (token != null && token.isEmpty) token = null;
    if (token != null &&
        (source._githubPath == null ||
            !RegExp(r'^[\x21-\x7e]+$').hasMatch(token))) {
      throw const PluginMarketplaceException(
        'Use a user-owned GitHub token with a GitHub repository source.',
        code: 'credentials',
      );
    }
    final credential = token == null
        ? 'public'
        : sha256.convert(utf8.encode(token)).toString();
    final cacheKey = sha256
        .convert(utf8.encode('${source.key}\n$credential'))
        .toString();
    return _loads.putIfAbsent(cacheKey, () {
      final future = _load(source, token, cacheKey);
      // Register cleanup without creating an unobserved error future.
      unawaited(
        future.then<void>(
          (_) => _loads.remove(cacheKey),
          onError: (Object _, StackTrace _) {
            _loads.remove(cacheKey);
          },
        ),
      );
      return future;
    });
  }

  Future<PluginRepositoryCatalog> _load(
    PluginRepositorySource source,
    String? token,
    String cacheKey,
  ) async {
    final old = _cache[cacheKey] ?? await _readCache(source, cacheKey);
    try {
      final descriptor = await _document(
        _descriptorUri(source, token != null),
        old?.descriptor,
        token: token,
      );
      final repo = _parseDescriptor(descriptor.bytes);
      if (old != null &&
          _parseDescriptor(old.descriptor.bytes)['id'] != repo['id']) {
        _bad(
          'The repository identity changed. Remove and add the source to trust its new identity.',
        );
      }
      final indexUri = source._githubPath != null && token != null
          ? _contentsUri(source, 'modules.json')
          : descriptor.uri.resolve(repo['modules'] as String);
      final index = await _document(indexUri, old?.index, token: token);
      final fetchedAt = DateTime.now().toUtc();
      final catalog = _parseCatalog(
        source,
        repo,
        index.bytes,
        fetchedAt: fetchedAt,
      );
      final next = _CatalogCache(descriptor, index, fetchedAt);
      _cache[cacheKey] = next;
      await _writeCache(source, cacheKey, next);
      return catalog;
    } catch (error) {
      if (old != null) {
        _cache[cacheKey] = old;
        return _parseCatalog(
          source,
          _parseDescriptor(old.descriptor.bytes),
          old.index.bytes,
          fetchedAt: old.fetchedAt,
          fromCache: true,
          error: _message(error),
        );
      }
      if (error is PluginMarketplaceException) rethrow;
      throw PluginMarketplaceException(_message(error), code: 'schema');
    }
  }

  /// Prefer release packages. The v1 source registry remains unchanged.
  Future<Uint8List> downloadPackage(
    PluginMarketModule module, {
    String? token,
    void Function(int received, int? total)? onProgress,
  }) async {
    _checkAlive();
    final github = _githubSource(module);
    if (github == null) throw _sourceOnly();
    token = _checkedToken(token);
    final release = await _findRelease(github, module.version, token);
    if (release != null) {
      final assets = _releaseAssets(release);
      final packages = assets
          .where((a) => a.name.toLowerCase().endsWith('.fppplugin'))
          .toList();
      if (packages.isNotEmpty) {
        final named = packages
            .where(
              (a) => {
                '${module.id}.fppplugin',
                '${module.id}-${module.version}.fppplugin',
                '${module.id}-v${module.version}.fppplugin',
              }.contains(a.name),
            )
            .toList();
        final asset = packages.length == 1
            ? packages.single
            : named.length == 1
            ? named.single
            : null;
        if (asset == null) {
          throw const PluginMarketplaceException(
            'This release contains multiple plugin packages. Ask the author to name the package using its plugin ID.',
            code: 'ambiguous_package',
          );
        }
        if (asset.size > storage.pluginMaxPackageBytes) _tooLarge();
        final response = await _fetchAsset(
          asset,
          github,
          token,
          maxBytes: storage.pluginMaxPackageBytes,
          onProgress: onProgress,
        );
        _requireOk(response);
        final bytes = response.bytes;
        // asset.size 是 GitHub 声明的安装包原始大小；response.bytes 已由
        // _fetch 解压，因此这里比较的是同一层面的字节数，与传输编码无关。
        if (asset.size != bytes.length) {
          throw const PluginMarketplaceException(
            'The package download is incomplete.',
            code: 'download_size',
          );
        }
        await _verifyChecksum(asset, assets, bytes, github, token);
        await _validatePackage(bytes, module);
        return bytes;
      }
    }
    return _packagePinnedSource(github, module, onProgress, token);
  }

  Future<Map<String, dynamic>?> _findRelease(
    String github,
    String version,
    String? token,
  ) async {
    for (final tag in ['v$version', version]) {
      final uri = Uri.https(
        'api.github.com',
        '/repos/$github/releases/tags/$tag',
      );
      final response = await _fetch(
        uri,
        maxBytes: _maxJsonBytes,
        token: token,
        headers: {'Accept': 'application/vnd.github+json'},
      );
      if (response.status == 404) continue;
      _requireOk(response);
      final release = _object(_decodeJson(response.bytes), 'release');
      if (_releaseMatches(release, version)) return release;
      _bad('The release tag does not match the requested plugin version.');
    }
    final response = await _fetch(
      Uri.https('api.github.com', '/repos/$github/releases', {
        'per_page': '100',
      }),
      maxBytes: _maxJsonBytes,
      token: token,
      headers: {'Accept': 'application/vnd.github+json'},
    );
    if (response.status == 404) return null;
    _requireOk(response);
    final releases = _array(_decodeJson(response.bytes), 'releases', 100);
    for (final tag in ['v$version', version]) {
      final matches = releases
          .map((value) => _object(value, 'release'))
          .where((r) => r['tag_name'] == tag && _releaseMatches(r, version))
          .toList();
      if (matches.length > 1) {
        _bad('Duplicate releases for this plugin version.');
      }
      if (matches.isNotEmpty) return matches.single;
    }
    return null;
  }

  bool _releaseMatches(Map<String, dynamic> release, String version) =>
      release['draft'] != true &&
      (release['tag_name'] == version || release['tag_name'] == 'v$version');

  List<_ReleaseAsset> _releaseAssets(Map<String, dynamic> release) {
    final names = <String>{};
    return _array(release['assets'], 'release.assets', 1000).map((value) {
      final data = _object(value, 'release asset');
      final name = _text(data['name'], 'asset.name', 240);
      if (!names.add(name)) _bad('Duplicate release asset names.');
      final size = data['size'];
      if (size is! int || size < 0) _bad('Invalid release asset size.');
      return _ReleaseAsset(
        name,
        _httpsUri(_text(data['browser_download_url'], 'asset.url', 2048)),
        size,
        data['digest'],
        data['id'] is int && (data['id'] as int) > 0 ? data['id'] as int : null,
      );
    }).toList();
  }

  Future<_Response> _fetchAsset(
    _ReleaseAsset asset,
    String github,
    String? token, {
    required int maxBytes,
    void Function(int received, int? total)? onProgress,
  }) {
    final authenticated = token != null && asset.id != null;
    return _fetch(
      authenticated
          ? Uri.https(
              'api.github.com',
              '/repos/$github/releases/assets/${asset.id}',
            )
          : asset.uri,
      maxBytes: maxBytes,
      token: authenticated ? token : null,
      headers: {'Accept': 'application/octet-stream'},
      onProgress: onProgress,
    );
  }

  Future<void> _verifyChecksum(
    _ReleaseAsset asset,
    List<_ReleaseAsset> assets,
    Uint8List bytes,
    String github,
    String? token,
  ) async {
    final actual = sha256.convert(bytes).toString();
    if (asset.digest != null &&
        (asset.digest is! String || asset.digest != 'sha256:$actual')) {
      throw const PluginMarketplaceException(
        'The release package checksum does not match.',
        code: 'checksum',
      );
    }
    final sidecars = assets
        .where(
          (a) =>
              a.name == '${asset.name}.sha256' ||
              a.name ==
                  asset.name.replaceFirst(
                    RegExp(r'\.fppplugin$', caseSensitive: false),
                    '.sha256',
                  ) ||
              {
                'sha256sums',
                'sha256sums.txt',
                'checksums.sha256',
              }.contains(a.name.toLowerCase()),
        )
        .toList();
    for (final sidecar in sidecars) {
      final response = await _fetchAsset(
        sidecar,
        github,
        token,
        maxBytes: 64 * 1024,
      );
      _requireOk(response);
      final lines = utf8.decode(response.bytes).split(RegExp(r'\r?\n'));
      final matching = <String>[];
      for (final line in lines) {
        final match = RegExp(r'^([A-Fa-f0-9]{64})(?:[ \t]+[* ]?(.+))?$')
            .firstMatch(line.trim());
        if (match != null &&
            (match.group(2) == asset.name ||
                (match.group(2) == null &&
                    sidecar.name != 'checksums.sha256' &&
                    lines.where((v) => v.trim().isNotEmpty).length == 1))) {
          matching.add(match.group(1)!.toLowerCase());
        }
      }
      if (matching.length != 1 || matching.single != actual) {
        throw const PluginMarketplaceException(
          'The package SHA-256 file is missing a unique matching checksum.',
          code: 'checksum',
        );
      }
    }
  }

  Future<Uint8List> _packagePinnedSource(
    String github,
    PluginMarketModule module,
    void Function(int received, int? total)? onProgress,
    String? token,
  ) async {
    final prefix =
        '/$github/${module.sourceCommit}/${module.sourcePath == '.' ? '' : '${module.sourcePath}/'}';
    Uri sourceUri(String path) => token == null
        ? Uri.https('raw.githubusercontent.com', '$prefix$path')
        : Uri.https(
            'api.github.com',
            '/repos/$github/contents/${module.sourcePath == '.' ? '' : '${module.sourcePath}/'}$path',
            {'ref': module.sourceCommit},
          );
    final response = await _fetch(
      sourceUri('manifest.json'),
      maxBytes: storage.pluginMaxJsonBytes,
      token: token,
    );
    if (response.status == 404) throw _sourceOnly();
    _requireOk(response);
    final manifest = _manifest(response.bytes, module);
    final paths = <String>{
      if (manifest.modulePath != null) manifest.modulePath!,
      if (manifest.basicInfo.iconPath != null) manifest.basicInfo.iconPath!,
      for (final pack in manifest.iconPacks)
        ...PluginIconPack.fromJson(pack).icons.values,
      for (final theme in manifest.themes)
        if (PluginThemePreset.fromJson(theme).wallpaperPath
            case final String path)
          path,
    };
    for (final catalog in manifest.aiConfigs) {
      PluginAiCatalog.fromJson(catalog);
    }
    if (paths.length >= 256) _tooLarge();
    final archive = Archive()
      ..add(
        ArchiveFile('manifest.json', response.bytes.length, response.bytes),
      );
    var received = response.bytes.length;
    onProgress?.call(received, null);
    for (final path in paths) {
      storage.validatePluginRelativePath(path);
      final file = await _fetch(
        sourceUri(path),
        maxBytes: storage.pluginMaxModuleBytes,
        token: token,
      );
      if (file.status == 404) throw _sourceOnly();
      _requireOk(file);
      received += file.bytes.length;
      if (received > storage.pluginMaxExpandedBytes) _tooLarge();
      archive.add(ArchiveFile(path, file.bytes.length, file.bytes));
      onProgress?.call(received, null);
    }
    final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
    if (bytes.length > storage.pluginMaxPackageBytes) _tooLarge();
    await _validatePackage(bytes, module);
    return bytes;
  }

  PluginManifest _manifest(Uint8List bytes, PluginMarketModule module) {
    try {
      final manifest = PluginManifest.fromJson(
        _object(_decodeJson(bytes), 'manifest'),
      );
      if (manifest.id != module.id ||
          manifest.version != module.version ||
          manifest.apiVersion != module.apiVersion ||
          manifest.appVersion != module.appVersion) {
        throw const PluginMarketplaceException(
          'The package identity, version, API or app version range differs from the marketplace entry.',
          code: 'package_identity',
        );
      }
      return manifest;
    } on PluginMarketplaceException {
      rethrow;
    } catch (_) {
      throw const PluginMarketplaceException(
        'The plugin manifest is invalid.',
        code: 'invalid_package',
      );
    }
  }

  Future<void> _validatePackage(
    Uint8List bytes,
    PluginMarketModule module,
  ) async {
    // The normal host inspector performs full contribution, asset and quota
    // validation without initializing storage or invoking guest code.
    final inspector = PluginManager(
      root: Directory.systemTemp,
      appVersion: '0.0.0',
      catalog: PluginNodeCatalog(),
      runtime: CallbackPluginRuntime(
        (_, _, _, _) => throw StateError(
          'Marketplace inspection cannot execute plugin code.',
        ),
      ),
    );
    try {
      final package = storage.decodePluginPackage(bytes);
      _manifest(package.files['manifest.json']!, module);
      await inspector.inspectPackage(bytes);
    } on PluginMarketplaceException {
      rethrow;
    } catch (_) {
      throw const PluginMarketplaceException(
        'The downloaded plugin package is invalid.',
        code: 'invalid_package',
      );
    } finally {
      inspector.dispose();
    }
  }

  Future<_Document> _document(
    Uri uri,
    _Document? cached, {
    String? token,
  }) async {
    final same = cached != null && cached.uri == uri;
    final response = await _fetch(
      uri,
      maxBytes: _maxJsonBytes,
      token: token,
      headers: {
        if (same && cached.etag != null) 'If-None-Match': cached.etag!,
        if (same && cached.modified != null)
          'If-Modified-Since': cached.modified!,
      },
    );
    if (response.status == 304 && same) return cached;
    _requireOk(response);
    return _Document(
      response.uri,
      response.bytes,
      _validator(response.headers['etag']),
      _validator(response.headers['last-modified']),
    );
  }

  Future<_Response> _fetch(
    Uri initial, {
    required int maxBytes,
    String? token,
    Map<String, String> headers = const {},
    void Function(int received, int? total)? onProgress,
  }) async {
    _checkAlive();
    final abort = Completer<void>();
    _aborters.add(abort);
    var timedOut = false;
    final timer = Timer(_requestTimeout, () {
      timedOut = true;
      if (!abort.isCompleted) abort.complete();
    });
    try {
      return await (() async {
        var uri = initial;
        for (var redirects = 0; redirects <= 3; redirects++) {
          _httpsUri(uri.toString());
          if (token != null && uri.host != 'api.github.com') {
            throw const PluginMarketplaceException(
              'Credentials may only be sent to the GitHub API.',
              code: 'credentials',
            );
          }
          final request =
              http.AbortableRequest('GET', uri, abortTrigger: abort.future)
                ..followRedirects = false
                ..headers.addAll({
                  'Accept': 'application/vnd.github.raw+json',
                  'User-Agent': 'FFmpegPlusPlus-Marketplace/1',
                  ...headers,
                  if (token != null) 'Authorization': 'Bearer $token',
                });
          final response = await _client.send(request);
          if ([301, 302, 303, 307, 308].contains(response.statusCode)) {
            await response.stream.listen((_) {}).cancel();
            if (token != null ||
                redirects == 3 ||
                response.headers['location'] == null) {
              throw const PluginMarketplaceException(
                'The repository request was redirected unexpectedly.',
                code: 'redirect',
              );
            }
            uri = uri.resolve(response.headers['location']!);
            continue;
          }
          if (response.statusCode != 200) {
            await response.stream.listen((_) {}).cancel();
            return _Response(
              uri,
              response.statusCode,
              Uint8List(0),
              response.headers,
            );
          }
          final declared = response.contentLength;
          if (declared != null && declared > maxBytes) {
            await response.stream.listen((_) {}).cancel();
            _tooLarge();
          }
          // dart:io 在 autoUncompress 下会自动解压 gzip，但保留的是压缩后的
          // Content-Length 头：该长度描述的是网络字节，不是这里收到的明文字节。
          // 直接比较会把所有 gzip 响应误判成「下载不完整」。
          final decompressed = _autoDecompressed(response.headers);
          final total = decompressed ? null : declared;
          final buffer = BytesBuilder(copy: false);
          await for (final chunk in response.stream) {
            if (buffer.length + chunk.length > maxBytes) _tooLarge();
            buffer.add(chunk);
            onProgress?.call(buffer.length, total);
          }
          if (total != null && buffer.length != total) {
            throw const PluginMarketplaceException(
              'The server response was incomplete.',
              code: 'download_size',
            );
          }
          return _Response(
            uri,
            response.statusCode,
            buffer.takeBytes(),
            response.headers,
          );
        }
        throw const PluginMarketplaceException(
          'Too many redirects.',
          code: 'redirect',
        );
      })().timeout(_requestTimeout);
    } on PluginMarketplaceException {
      rethrow;
    } on TimeoutException {
      throw const PluginMarketplaceException(
        'The marketplace request timed out. Try again.',
        code: 'timeout',
      );
    } catch (_) {
      if (timedOut) {
        throw const PluginMarketplaceException(
          'The marketplace request timed out. Try again.',
          code: 'timeout',
        );
      }
      throw const PluginMarketplaceException(
        'Unable to reach the plugin source. Check the network and repository access.',
        code: 'network',
      );
    } finally {
      timer.cancel();
      if (!abort.isCompleted) abort.complete();
      _aborters.remove(abort);
    }
  }

  Future<_CatalogCache?> _readCache(
    PluginRepositorySource source,
    String key,
  ) async {
    final directory = cacheDirectory;
    if (directory == null) return null;
    try {
      await _checkCacheDirectory(directory, create: false);
      final file = File('${directory.path}/$key.json');
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await file.length() > _maxCacheBytes) {
        return null;
      }
      final data = _object(
        _decodeJson(await _readBoundedFile(file, _maxCacheBytes)),
        'cache',
      );
      if (data['source_key'] != source.key) return null;
      final descriptor = _Document.fromJson(
        _object(data['descriptor'], 'cached descriptor'),
      );
      final index = _Document.fromJson(_object(data['index'], 'cached index'));
      final fetchedAt = DateTime.parse(data['fetched_at'] as String);
      _parseCatalog(
        source,
        _parseDescriptor(descriptor.bytes),
        index.bytes,
        fetchedAt: fetchedAt,
      );
      return _CatalogCache(descriptor, index, fetchedAt);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(
    PluginRepositorySource source,
    String key,
    _CatalogCache cache,
  ) async {
    final directory = cacheDirectory;
    if (directory == null) return;
    File? temporary;
    try {
      await _checkCacheDirectory(directory, create: true);
      final target = File('${directory.path}/$key.json');
      if (await FileSystemEntity.type(target.path, followLinks: false) ==
          FileSystemEntityType.link) {
        return;
      }
      temporary = File(
        '${target.path}.${Random.secure().nextInt(0x7fffffff)}.tmp',
      );
      final bytes = utf8.encode(
        jsonEncode({
          'source_key': source.key,
          'descriptor': cache.descriptor.toJson(),
          'index': cache.index.toJson(),
          'fetched_at': cache.fetchedAt.toIso8601String(),
        }),
      );
      if (bytes.length > _maxCacheBytes) return;
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(target.path);
      temporary = null;
    } catch (_) {
      // A cache write failure does not discard an otherwise valid response.
    } finally {
      if (temporary != null && await temporary.exists()) {
        try {
          await temporary.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _checkCacheDirectory(
    Directory location, {
    required bool create,
  }) async {
    var directory = location.absolute;
    while (true) {
      if (await FileSystemEntity.type(directory.path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw const FileSystemException(
          'Cache directory cannot traverse symbolic links.',
        );
      }
      final parent = directory.parent;
      if (parent.path == directory.path) break;
      directory = parent;
    }
    if (create) await location.create(recursive: true);
  }

  void _checkAlive() {
    if (_disposed) throw StateError('PluginMarketplace has been disposed.');
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final abort in _aborters) {
      if (!abort.isCompleted) abort.complete();
    }
    _client.close();
  }
}

class _Response {
  _Response(this.uri, this.status, this.bytes, this.headers);
  final Uri uri;
  final int status;
  final Uint8List bytes;
  final Map<String, String> headers;
}

class _Document {
  _Document(this.uri, this.bytes, this.etag, this.modified);
  final Uri uri;
  final Uint8List bytes;
  final String? etag, modified;
  Map<String, dynamic> toJson() => {
    'uri': uri.toString(),
    'bytes': base64Encode(bytes),
    'etag': etag,
    'modified': modified,
  };
  factory _Document.fromJson(Map<String, dynamic> json) {
    final bytes = base64Decode(json['bytes'] as String);
    if (bytes.length > _maxJsonBytes) _tooLarge();
    return _Document(
      _httpsUri(json['uri'] as String),
      bytes,
      _validator(json['etag']),
      _validator(json['modified']),
    );
  }
}

class _CatalogCache {
  _CatalogCache(this.descriptor, this.index, this.fetchedAt);
  final _Document descriptor, index;
  final DateTime fetchedAt;
}

class _ReleaseAsset {
  _ReleaseAsset(this.name, this.uri, this.size, this.digest, this.id);
  final String name;
  final Uri uri;
  final int size;
  final Object? digest;
  final int? id;
}

Map<String, dynamic> _parseDescriptor(Uint8List bytes) {
  final repo = _object(_decodeJson(bytes), 'repository');
  _fields(
    repo,
    {'schema_version', 'id', 'name', 'description', 'homepage', 'modules'},
    {},
    'repository',
  );
  _schemaVersion(repo['schema_version']);
  _identifier(repo['id']);
  _text(repo['name'], 'repository.name', 120);
  _text(repo['description'], 'repository.description', 500);
  _httpsUri(_text(repo['homepage'], 'repository.homepage', 2048));
  if (repo['modules'] != 'modules.json') {
    _bad('Repository modules must name modules.json.');
  }
  return repo;
}

PluginRepositoryCatalog _parseCatalog(
  PluginRepositorySource source,
  Map<String, dynamic> repo,
  Uint8List bytes, {
  required DateTime fetchedAt,
  bool fromCache = false,
  String? error,
}) {
  final index = _object(_decodeJson(bytes), 'index');
  _fields(index, {'schema_version', 'repository', 'modules'}, {}, 'index');
  _schemaVersion(index['schema_version']);
  if (index['repository'] != repo['id']) {
    _bad('Index repository ID does not match the descriptor.');
  }
  final modules = _array(index['modules'], 'modules', 10000)
      .map((value) => PluginMarketModule.fromJson(_object(value, 'module')))
      .toList();
  if (modules.map((m) => m.id).toSet().length != modules.length) {
    _bad('Duplicate plugin IDs.');
  }
  return PluginRepositoryCatalog(
    source: source,
    id: repo['id'] as String,
    name: repo['name'] as String,
    description: repo['description'] as String,
    modules: modules,
    fromCache: fromCache,
    error: error,
    fetchedAt: fetchedAt,
  );
}

Uri _descriptorUri(PluginRepositorySource source, bool private) {
  if (source._githubPath == null) return Uri.parse(source.location);
  return private
      ? _contentsUri(source, 'repo.json')
      : Uri.https(
          'raw.githubusercontent.com',
          '/${source._githubPath}/${source.ref}/repo.json',
        );
}

Uri _contentsUri(PluginRepositorySource source, String path) => Uri.https(
  'api.github.com',
  '/repos/${source._githubPath}/contents/$path',
  {'ref': source.ref},
);

String? _githubSource(PluginMarketModule module) {
  final uri = module.sourceRepo;
  if (uri.host.toLowerCase() != 'github.com' || uri.pathSegments.length != 2) {
    return null;
  }
  return '${uri.pathSegments[0]}/${uri.pathSegments[1].substring(0, uri.pathSegments[1].length - 4)}';
}

PluginMarketplaceException _sourceOnly() => const PluginMarketplaceException(
  'This plugin provides source code only. Ask the author for a .fppplugin release, or build the pinned source and import the package.',
  code: 'source_only',
);

/// dart:io 是否会自动解压该响应。
///
/// 只有 Content-Encoding 恰好是 gzip 时 HTTP 客户端才解压（见 SDK
/// _getCompressionState），此时 Content-Length 描述压缩后的网络字节，
/// 无法与解压后的长度对比；其他编码则按原样返回，长度对比仍然有效。
bool _autoDecompressed(Map<String, String> headers) =>
    headers['content-encoding']?.trim().toLowerCase() == 'gzip';

void _requireOk(_Response response) {
  if (response.status != 200) {
    throw PluginMarketplaceException(
      'Plugin source returned HTTP ${response.status}. Private repositories require a user-owned token with Contents: Read access.',
      code: 'http_${response.status}',
    );
  }
}

String _message(Object error) => error is PluginMarketplaceException
    ? error.message
    : error is FormatException
    ? 'Invalid marketplace data: ${error.message}'
    : 'Unable to refresh the plugin source. Check the network and repository access.';

String? _checkedToken(String? token) {
  if (token == null || token.isEmpty) return null;
  if (!RegExp(r'^[\x21-\x7e]+$').hasMatch(token)) {
    throw const PluginMarketplaceException(
      'Invalid repository credential.',
      code: 'credentials',
    );
  }
  return token;
}

Never _bad(String message) => throw FormatException(message);
Never _tooLarge() => throw const PluginMarketplaceException(
  'The plugin source response exceeds the allowed size.',
  code: 'size_limit',
);

void _schemaVersion(Object? value) {
  if (value is! int || value != 1) {
    _bad('Unsupported marketplace schema_version; expected 1.');
  }
}

Map<String, dynamic> _object(Object? value, String label) {
  if (value is! Map<String, dynamic>) _bad('$label must be an object.');
  return value;
}

void _fields(
  Map<String, dynamic> value,
  Set<String> required,
  Set<String> optional,
  String label,
) {
  if (!value.keys.toSet().containsAll(required)) {
    _bad('$label is missing required fields.');
  }
  if (value.keys.any(
    (key) => !required.contains(key) && !optional.contains(key),
  )) {
    _bad('$label contains unknown fields.');
  }
}

String _text(Object? value, String label, int max) {
  if (value is! String ||
      value.length > max ||
      value.trim().isEmpty ||
      value.contains('\u0000')) {
    _bad('$label must be nonempty text of at most $max characters.');
  }
  return value;
}

List<dynamic> _array(Object? value, String label, int max) {
  if (value is! List || value.length > max) {
    _bad('$label must be an array of at most $max entries.');
  }
  return value;
}

String _identifier(Object? value, {bool module = false}) {
  final id = _text(value, 'id', 128);
  if (id.length < 3 ||
      !RegExp(
        r'^[a-z][a-z0-9]*(?:[.-][a-z0-9]+)*[.][a-z0-9]+(?:[.-][a-z0-9]+)*$',
      ).hasMatch(id) ||
      (module && _reserved(id.split('.').first))) {
    _bad('Invalid lowercase reverse-domain ID.');
  }
  return id;
}

bool _reserved(String value) => RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$',
  caseSensitive: false,
).hasMatch(value);

void _sourcePath(String value) {
  if (value == '.') return;
  if (value
      .split('/')
      .any(
        (part) =>
            !RegExp(r'^[A-Za-z0-9_][A-Za-z0-9._-]*$').hasMatch(part) ||
            part == '.' ||
            part == '..' ||
            part.toLowerCase() == '.git' ||
            part.endsWith('.') ||
            _reserved(part.split('.').first),
      )) {
    _bad('source.path must be a safe relative POSIX path.');
  }
}

Uri _httpsUri(String value, {bool git = false}) {
  if (value.length > 2048 || RegExp(r'[\s\x00-\x20\x7f]').hasMatch(value)) {
    _bad('Invalid HTTPS URL.');
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      uri.port != 443) {
    _bad('URLs must use HTTPS without credentials, fragments or custom ports.');
  }
  if (git &&
      (RegExp(r'/(?:\.|\.\.)(?:/|$)').hasMatch(value) ||
          uri.hasQuery ||
          !RegExp(r'^/[A-Za-z0-9._~/-]+\.git$').hasMatch(uri.path) ||
          value.contains('%') ||
          uri.path
              .substring(1)
              .split('/')
              .any((p) => p.isEmpty || p == '.' || p == '..'))) {
    _bad('source.repo must be a canonical HTTPS .git URL.');
  }
  return uri;
}

String? _validator(Object? value) =>
    value is String &&
        value.length <= 1024 &&
        !RegExp(r'[\r\n\x00]').hasMatch(value)
    ? value
    : null;

Future<Uint8List> _readBoundedFile(File file, int limit) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    if (bytes.length + chunk.length > limit) _tooLarge();
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

Object? _decodeJson(Uint8List bytes) {
  final text = utf8.decode(bytes);
  _DuplicateKeyScanner(text).scan();
  return jsonDecode(text);
}

/// Scan before decoding so nesting and duplicate keys (including escapes) are bounded.
class _DuplicateKeyScanner {
  _DuplicateKeyScanner(this.text);
  final String text;
  int at = 0;
  int nodes = 0;
  void scan() {
    _value(0);
    _space();
    if (at != text.length) _bad('Unexpected data after JSON.');
  }

  void _space() {
    while (at < text.length &&
        const [9, 10, 13, 32].contains(text.codeUnitAt(at))) {
      at++;
    }
  }

  String _string() {
    final start = at++;
    while (at < text.length) {
      final char = text.codeUnitAt(at++);
      if (char == 34) return jsonDecode(text.substring(start, at)) as String;
      if (char == 92) at++;
    }
    _bad('Unterminated JSON string.');
  }

  void _take(int char) {
    _space();
    if (at >= text.length || text.codeUnitAt(at++) != char) {
      _bad('Invalid JSON structure.');
    }
  }

  void _value(int depth) {
    if (depth > 48 || ++nodes > 1000000) {
      _bad('JSON is too deeply nested or complex.');
    }
    _space();
    if (at >= text.length) _bad('Unexpected end of JSON.');
    final char = text.codeUnitAt(at);
    if (char == 123) {
      at++;
      _space();
      if (at < text.length && text.codeUnitAt(at) == 125) {
        at++;
        return;
      }
      final keys = <String>{};
      while (true) {
        _space();
        if (at >= text.length || text.codeUnitAt(at) != 34) {
          _bad('Invalid JSON object key.');
        }
        if (!keys.add(_string())) _bad('Duplicate JSON keys are forbidden.');
        _take(58);
        _value(depth + 1);
        _space();
        if (at < text.length && text.codeUnitAt(at) == 125) {
          at++;
          return;
        }
        _take(44);
      }
    }
    if (char == 91) {
      at++;
      _space();
      if (at < text.length && text.codeUnitAt(at) == 93) {
        at++;
        return;
      }
      while (true) {
        _value(depth + 1);
        _space();
        if (at < text.length && text.codeUnitAt(at) == 93) {
          at++;
          return;
        }
        _take(44);
      }
    }
    if (char == 34) {
      _string();
      return;
    }
    final start = at;
    while (at < text.length &&
        !const [9, 10, 13, 32, 44, 93, 125].contains(text.codeUnitAt(at))) {
      at++;
    }
    if (at == start) _bad('Invalid JSON value.');
  }
}
