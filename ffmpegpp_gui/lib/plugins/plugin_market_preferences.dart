import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../services/bounded_data.dart';
import 'plugin_marketplace.dart';

/// Marketplace preferences are separate from executable plugin storage.
/// Credentials never enter the JSON file, caches, or exported app settings.
class PluginMarketPreferences extends ChangeNotifier {
  PluginMarketPreferences({
    Future<Directory> Function()? supportDirectory,
    FlutterSecureStorage? secureStorage,
  }) : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
       _secureStorage = secureStorage ?? const FlutterSecureStorage();

  final Future<Directory> Function() _supportDirectory;
  final FlutterSecureStorage _secureStorage;
  List<PluginRepositorySource> _sources = [
    PluginRepositorySource(defaultPluginRepositoryUrl),
  ];
  bool _hideSourceWarning = false;
  bool _loaded = false;
  bool _loadFailed = false;
  Future<void> _writes = Future<void>.value();

  List<PluginRepositorySource> get sources => List.unmodifiable(_sources);
  bool get hideSourceWarning => _hideSourceWarning;
  bool get loaded => _loaded;

  Future<File> _file() async {
    final directory = await _supportDirectory();
    return File(
      '${directory.path}${Platform.pathSeparator}plugin_marketplace.json',
    );
  }

  Future<void> load() async {
    if (_loaded) return;
    try {
      final file = await _file();
      if (await file.exists()) {
        final json = jsonDecode(
          await readBoundedText(file, maxBytes: 128 * 1024),
        );
        if (json is! Map<String, dynamic> ||
            json['version'] != 1 ||
            json['sources'] is! List ||
            (json['sources'] as List).length > 32 ||
            json['hide_source_warning'] is! bool) {
          throw const FormatException('Invalid marketplace preferences.');
        }
        final sources = <PluginRepositorySource>[
          PluginRepositorySource(defaultPluginRepositoryUrl),
        ];
        for (final value in json['sources'] as List) {
          if (value is! Map<String, dynamic> ||
              value['location'] is! String ||
              value['ref'] is! String) {
            throw const FormatException('Invalid repository source.');
          }
          final source = PluginRepositorySource(
            value['location'] as String,
            ref: value['ref'] as String,
          );
          if (!sources.any((item) => _same(item, source))) sources.add(source);
        }
        _sources = sources;
        _hideSourceWarning = json['hide_source_warning'] as bool;
      }
      _loadFailed = false;
      _loaded = true;
      notifyListeners();
    } catch (_) {
      // A failed read must not overwrite an existing settings file.
      _loadFailed = true;
      rethrow;
    }
  }

  Future<void> addSource(
    PluginRepositorySource source, {
    bool hideWarning = false,
  }) => _change(() async {
    if (_sources.any((item) => _same(item, source))) {
      throw const FormatException('This repository source is already added.');
    }
    if (_sources.length >= 32) {
      throw const FormatException(
        'At most 32 repository sources are supported.',
      );
    }
    final sources = [..._sources, source];
    await _persist(sources, _hideSourceWarning || hideWarning);
    _sources = sources;
    _hideSourceWarning = _hideSourceWarning || hideWarning;
    notifyListeners();
  });

  Future<void> removeSource(PluginRepositorySource source) => _change(() async {
    if (isDefaultSource(source)) {
      throw const FormatException('The default repository cannot be removed.');
    }
    final sources = _sources.where((item) => !_same(item, source)).toList();
    await _persist(sources, _hideSourceWarning);
    _sources = sources;
    notifyListeners();
  });

  Future<void> showSourceWarningAgain() => _change(() async {
    await _persist(_sources, false);
    _hideSourceWarning = false;
    notifyListeners();
  });

  static bool isDefaultSource(PluginRepositorySource source) =>
      _same(source, PluginRepositorySource(defaultPluginRepositoryUrl));

  static bool _same(PluginRepositorySource a, PluginRepositorySource b) =>
      a.location == b.location && a.ref == b.ref;

  Future<void> _change(Future<void> Function() action) {
    final result = _writes.then((_) async {
      if (!_loaded) await load();
      if (_loadFailed) {
        throw const FormatException(
          'Marketplace settings could not be loaded.',
        );
      }
      await action();
    });
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> _persist(List<PluginRepositorySource> sources, bool hide) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final text = encodeBoundedJson({
      'version': 1,
      'hide_source_warning': hide,
      'sources': sources
          .map((source) => {'location': source.location, 'ref': source.ref})
          .toList(),
    }, maxBytes: 128 * 1024);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(text, flush: true);
    await temporary.rename(file.path);
  }

  String _credentialKey(PluginRepositorySource source) =>
      'ffmpegpp.marketplace.${sha256.convert(utf8.encode(source.location))}';

  Future<String?> tokenFor(PluginRepositorySource source) async {
    if (!_isGithub(source)) return null;
    try {
      return await _secureStorage.read(key: _credentialKey(source));
    } catch (_) {
      throw const FormatException(
        'Unable to read the repository credential from system storage.',
      );
    }
  }

  Future<void> saveToken(PluginRepositorySource source, String token) async {
    if (!_isGithub(source)) {
      throw const FormatException(
        'Credentials are only supported for GitHub repositories.',
      );
    }
    if (token.isNotEmpty &&
        (!RegExp(r'^[\x21-\x7e]+$').hasMatch(token) || token.length > 4096)) {
      throw const FormatException(
        'The access token contains invalid characters.',
      );
    }
    try {
      if (token.isEmpty) {
        await _secureStorage.delete(key: _credentialKey(source));
      } else {
        await _secureStorage.write(key: _credentialKey(source), value: token);
      }
    } catch (_) {
      throw const FormatException(
        'Unable to save the repository credential in system storage.',
      );
    }
    notifyListeners();
  }

  static bool _isGithub(PluginRepositorySource source) =>
      Uri.parse(source.location).host == 'github.com';
}
