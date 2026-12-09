import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

const int pluginIconMaxBytes = 512 * 1024;
const int pluginIconPackMaxBytes = 4 * 1024 * 1024;
const int pluginIconPackMaxIcons = 128;
const int pluginIconMaxDimension = 1024;

/// Declarative bitmap replacements, addressed by Tabler filename (without .svg).
/// No absolute paths, executable content, URLs or SVG resources are accepted.
final class PluginIconPack {
  PluginIconPack._(this.id, this._names, this.icons);

  factory PluginIconPack.fromJson(Map<String, dynamic> json) {
    const allowed = {'kind', 'schema_version', 'id', 'name', 'icons'};
    if (json.keys.any((key) => !allowed.contains(key)) ||
        json['kind'] != 'ffmpegpp.icon-pack' ||
        json['schema_version'] is! int ||
        json['schema_version'] != 1) {
      throw const FormatException('Unsupported icon-pack envelope.');
    }
    final id = json['id'];
    if (id is! String ||
        id.length > 64 ||
        !_fullMatch(r'^[a-z][a-z0-9_-]*$', id)) {
      throw const FormatException('Invalid icon-pack id.');
    }
    final names = _parseNames(json['name']);
    final raw = json['icons'];
    if (raw is! Map || raw.isEmpty || raw.length > pluginIconPackMaxIcons) {
      throw const FormatException('An icon pack must contain 1 to 128 icons.');
    }
    final icons = <String, String>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final path = entry.value;
      if (key is! String ||
          key.length > 64 ||
          !_fullMatch(r'^[a-z0-9]+(?:-[a-z0-9]+)*$', key)) {
        throw const FormatException('Icon keys must be Tabler filenames.');
      }
      icons[key] = _bitmapPath(path);
    }
    return PluginIconPack._(id, names, Map.unmodifiable(icons));
  }

  final String id;
  final Map<String, String> _names;
  final Map<String, String> icons;

  String get name => displayName();
  String displayName([String language = 'en']) {
    var locale = _locale(language, fallback: true);
    while (true) {
      final text = _names[locale];
      if (text != null) return text;
      final separator = locale.lastIndexOf('-');
      if (separator < 0) break;
      locale = locale.substring(0, separator);
    }
    return _names['en'] ?? _names.values.first;
  }

  Map<String, dynamic> toJson() => {
    'kind': 'ffmpegpp.icon-pack',
    'schema_version': 1,
    'id': id,
    'name': Map<String, String>.of(_names),
    'icons': Map<String, String>.of(icons),
  };
}

/// A catalog entry supplied only for an active, verified plugin by the host.
final class PluginIconPackSource {
  const PluginIconPackSource({
    required this.pluginId,
    required this.pack,
    this.pluginName,
  });

  final String pluginId;
  final PluginIconPack pack;
  final String? pluginName;
  String get id => '$pluginId/${pack.id}';
}

typedef PluginIconAssetLoader = Future<Uint8List> Function(
  String pluginId,
  String path, {
  required int maxBytes,
});

/// Host-owned snapshots. Refresh is injected to keep the declaration independent
/// of PluginManager and its manifest parser. A missing/failed pack uses builtins.
final class PluginIconRegistry extends ChangeNotifier {
  PluginIconRegistry();
  static final PluginIconRegistry instance = PluginIconRegistry();

  List<PluginIconPackSource> _catalog = const [];
  Map<String, Uint8List> _bytes = const {};
  String _selectedId = '';
  String? _failedId;
  bool _loading = false;
  bool _disposed = false;
  int _generation = 0;

  List<PluginIconPackSource> get catalog => _catalog;
  String get selectedId => _selectedId;
  String? get failedId => _failedId;
  bool get loading => _loading;
  Uint8List? bytesFor(String glyphKey) => _bytes[glyphKey];
  Uint8List? bytesForPack(String catalogId, String glyphKey) =>
      catalogId == _selectedId ? bytesFor(glyphKey) : null;

  Future<void> refresh({
    required String selectedId,
    required Iterable<PluginIconPackSource> activePacks,
    required PluginIconAssetLoader loadAsset,
  }) async {
    if (_disposed) return;
    final generation = ++_generation;
    final entries = <String, PluginIconPackSource>{};
    for (final source in activePacks) {
      if (source.pluginId.isNotEmpty && !source.pluginId.contains('/')) {
        entries.putIfAbsent(source.id, () => source);
      }
    }
    _catalog = List.unmodifiable(entries.values);
    final selected = entries[selectedId];
    _bytes = const {};
    _selectedId = '';
    _failedId = null;
    _loading = selected != null;
    notifyListeners();
    if (selected == null) return;

    try {
      final snapshot = <String, Uint8List>{};
      var total = 0;
      for (final entry in selected.pack.icons.entries) {
        final loaded = await loadAsset(
          selected.pluginId,
          entry.value,
          maxBytes: pluginIconMaxBytes,
        );
        if (_disposed || generation != _generation) return;
        if (loaded.isEmpty || loaded.length > pluginIconMaxBytes) {
          throw const FormatException('An icon image must be at most 512 KiB.');
        }
        // Clone before validating: the package reader cannot mutate our snapshot.
        final bytes = Uint8List.fromList(loaded).asUnmodifiableView();
        total += bytes.length;
        if (total > pluginIconPackMaxBytes) {
          throw const FormatException('Icon pack exceeds 4 MiB.');
        }
        validatePluginIconPackBytes(bytes, path: entry.value);
        await _decodeBitmap(bytes);
        if (_disposed || generation != _generation) return;
        snapshot[entry.key] = bytes;
      }
      _bytes = Map.unmodifiable(snapshot);
      _selectedId = selected.id;
    } catch (_) {
      if (_disposed || generation != _generation) return;
      _bytes = const {};
      _selectedId = '';
      _failedId = selected.id;
    }
    if (_disposed || generation != _generation) return;
    _loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _bytes = const {};
    _catalog = const [];
    super.dispose();
  }
}

Future<void> _decodeBitmap(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    if (codec.frameCount != 1) {
      throw const FormatException('Animated icon images are not supported.');
    }
    final frame = await codec.getNextFrame();
    frame.image.dispose();
  } finally {
    codec.dispose();
  }
}

/// Bounded header validation for installation and refresh. The registry also
/// decodes each bitmap before publishing it; widgets retain an error fallback.
void validatePluginIconPackBytes(Uint8List bytes, {required String path}) {
  _bitmapPath(path);
  if (bytes.isEmpty || bytes.length > pluginIconMaxBytes) {
    throw const FormatException('An icon image must be at most 512 KiB.');
  }
  final data = ByteData.sublistView(bytes);
  final extension = path.substring(path.lastIndexOf('.') + 1).toLowerCase();
  final (int, int) dimensions;
  if (extension == 'png') {
    if (bytes.length < 45 ||
        !_matches(bytes, 0, const [137, 80, 78, 71, 13, 10, 26, 10]) ||
        data.getUint32(8) != 13 ||
        !_ascii(bytes, 12, 'IHDR')) {
      throw const FormatException('Invalid PNG icon header.');
    }
    dimensions = (data.getUint32(16), data.getUint32(20));
    var offset = 8;
    var imageData = false;
    var ended = false;
    while (offset + 12 <= bytes.length) {
      final length = data.getUint32(offset);
      if (length > bytes.length - offset - 12) {
        throw const FormatException('Truncated PNG icon.');
      }
      if (_ascii(bytes, offset + 4, 'acTL')) {
        throw const FormatException('Animated icons are not supported.');
      }
      if (_ascii(bytes, offset + 4, 'IDAT') && length > 0) imageData = true;
      if (_ascii(bytes, offset + 4, 'IEND')) {
        ended = length == 0 && offset + 12 == bytes.length;
        break;
      }
      offset += length + 12;
    }
    if (!imageData || !ended) {
      throw const FormatException('Incomplete PNG icon.');
    }
  } else if (extension == 'webp') {
    if (bytes.length < 30 ||
        !_ascii(bytes, 0, 'RIFF') ||
        !_ascii(bytes, 8, 'WEBP') ||
        data.getUint32(4, Endian.little) != bytes.length - 8) {
      throw const FormatException('Invalid WebP icon header.');
    }
    if (_ascii(bytes, 12, 'VP8X')) {
      if (data.getUint32(16, Endian.little) != 10 || (bytes[20] & 2) != 0) {
        throw const FormatException('Invalid or animated WebP icon.');
      }
      dimensions = (_uint24(bytes, 24) + 1, _uint24(bytes, 27) + 1);
    } else if (_ascii(bytes, 12, 'VP8L') && bytes[20] == 0x2f) {
      final bits = data.getUint32(21, Endian.little);
      dimensions = ((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1);
    } else if (_ascii(bytes, 12, 'VP8 ') &&
        _matches(bytes, 23, const [0x9d, 0x01, 0x2a])) {
      dimensions = (
        data.getUint16(26, Endian.little) & 0x3fff,
        data.getUint16(28, Endian.little) & 0x3fff,
      );
    } else {
      throw const FormatException('Unsupported WebP icon encoding.');
    }
  } else {
    if (bytes.length < 4 ||
        bytes[0] != 0xff ||
        bytes[1] != 0xd8 ||
        bytes[bytes.length - 2] != 0xff ||
        bytes.last != 0xd9) {
      throw const FormatException('Invalid JPEG icon header.');
    }
    (int, int)? found;
    var offset = 2;
    while (offset + 4 <= bytes.length) {
      if (bytes[offset++] != 0xff) break;
      while (offset < bytes.length && bytes[offset] == 0xff) {
        offset++;
      }
      if (offset + 3 > bytes.length) break;
      final marker = bytes[offset++];
      if (marker == 0xda || marker == 0xd9) break;
      final length = data.getUint16(offset);
      if (length < 2 || offset + length > bytes.length) break;
      if (const {0xc0, 0xc1, 0xc2}.contains(marker) && length >= 8) {
        found = (data.getUint16(offset + 5), data.getUint16(offset + 3));
        break;
      }
      offset += length;
    }
    if (found == null) throw const FormatException('Missing JPEG dimensions.');
    dimensions = found;
  }
  if (dimensions.$1 < 1 ||
      dimensions.$2 < 1 ||
      dimensions.$1 > pluginIconMaxDimension ||
      dimensions.$2 > pluginIconMaxDimension) {
    throw const FormatException(
      'Icon dimensions must be within 1..1024 pixels.',
    );
  }
}

/// [assets] is keyed by package-relative path, never by an absolute filename.
void validatePluginIconPackAssets(
  PluginIconPack pack,
  Map<String, Uint8List> assets,
) {
  var total = 0;
  for (final path in pack.icons.values) {
    final bytes = assets[path];
    if (bytes == null) throw const FormatException('Missing icon-pack asset.');
    validatePluginIconPackBytes(bytes, path: path);
    total += bytes.length;
    if (total > pluginIconPackMaxBytes) {
      throw const FormatException('Icon pack exceeds 4 MiB.');
    }
  }
}

bool _matches(Uint8List bytes, int start, List<int> signature) =>
    start >= 0 &&
    start + signature.length <= bytes.length &&
    List.generate(
      signature.length,
      (index) => bytes[start + index] == signature[index],
    ).every((value) => value);
bool _ascii(Uint8List bytes, int start, String text) =>
    _matches(bytes, start, text.codeUnits);
int _uint24(Uint8List bytes, int start) =>
    bytes[start] | bytes[start + 1] << 8 | bytes[start + 2] << 16;

String _bitmapPath(Object? value) {
  if (value is! String ||
      value.isEmpty ||
      value.length > 240 ||
      value.startsWith('/') ||
      value.contains(r'\') ||
      value.runes.any((code) => code <= 32 || code == 127) ||
      value
          .split('')
          .any((char) => const {':', '%', '?', '#'}.contains(char)) ||
      value
          .split('/')
          .any((part) => part.isEmpty || part == '.' || part == '..') ||
      !RegExp(r'[.](png|webp|jpe?g)$', caseSensitive: false).hasMatch(value)) {
    throw const FormatException(
      'Icon paths must be package-relative PNG/WebP/JPEG files.',
    );
  }
  return value;
}

Map<String, String> _parseNames(Object? value) {
  if (value is String) return Map.unmodifiable({'en': _name(value)});
  if (value is! Map || value.isEmpty || value.length > 32) {
    throw const FormatException('Icon-pack names need 1 to 32 locales.');
  }
  final result = <String, String>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw const FormatException('Invalid name locale.');
    }
    final locale = _locale(entry.key as String);
    if (result.containsKey(locale)) {
      throw const FormatException('Duplicate name locale.');
    }
    result[locale] = _name(entry.value);
  }
  return Map.unmodifiable(result);
}

String _name(Object? value) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > 120 ||
      value.runes.any((code) => code < 32 || code == 127)) {
    throw const FormatException('Invalid icon-pack display name.');
  }
  return value.trim();
}

bool _fullMatch(String pattern, String value) {
  final match = RegExp(pattern).firstMatch(value);
  return match != null && match.start == 0 && match.end == value.length;
}

String _locale(String value, {bool fallback = false}) {
  final locale = value.replaceAll('_', '-').toLowerCase();
  if (locale.length > 63 ||
      !_fullMatch(r'^[a-z]{2,8}(?:-[a-z0-9]{1,8})*$', locale)) {
    if (fallback) return 'en';
    throw const FormatException('Invalid icon-pack locale.');
  }
  return locale;
}
