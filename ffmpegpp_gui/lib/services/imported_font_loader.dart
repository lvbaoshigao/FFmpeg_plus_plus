import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import 'bounded_data.dart';

/// Registers only custom fonts actually selected by the application.
///
/// Flutter retains registered font faces for the engine lifetime. Keeping the
/// unopened font directory out of FontLoader avoids permanently retaining every
/// imported font on startup. The loader itself never caches font bytes.
final class ImportedFontLoader {
  static final _engineLoader = ImportedFontLoader();

  /// One budget and registration cache per Flutter engine isolate.
  static ImportedFontLoader get shared => sharedOverride ?? _engineLoader;

  @visibleForTesting
  static ImportedFontLoader? sharedOverride;

  ImportedFontLoader({
    Future<void> Function(String family, Uint8List bytes)? register,
  }) : _register = register ?? _registerFont;

  final Future<void> Function(String, Uint8List) _register;
  final Set<String> _loaded = {};
  final Map<String, Future<bool>> _pending = {};
  static const _maxFontBytes = 32 * 1024 * 1024;
  static const _maxRegisteredBytes = 64 * 1024 * 1024;
  int _registeredBytes = 0;
  int _reservedBytes = 0;

  Future<bool> ensureLoaded(String family, Iterable<Directory> directories) =>
      _loadFamily(family, () => _load(family, directories));

  /// Reads a picker source once, persists those exact bounded bytes, and shares
  /// registration identity with startup and detached-window configuration loads.
  Future<bool> importFont(
    String family, {
    required Stream<List<int>> Function() source,
    required File destination,
    int? knownBytes,
  }) => _loadFamily(family, () => _readAndRegister(
    family, source, knownBytes: knownBytes, destination: destination,
  ));

  Future<bool> _loadFamily(String family, Future<bool> Function() load) {
    if (family.isEmpty ||
        family.contains('/') ||
        family.contains(String.fromCharCode(92)) ||
        family == '.' ||
        family == '..') {
      return Future.value(false);
    }
    if (_loaded.contains(family)) return Future.value(true);
    if (!_pending.containsKey(family) && (_pending.length >= 4 || _loaded.length >= 64)) {
      return Future.value(false);
    }
    return _pending[family] ??= Future<bool>.sync(load).whenComplete(() {
      _pending.remove(family);
    });
  }

  Future<bool> _load(String family, Iterable<Directory> directories) async {
    for (final directory in directories) {
      for (final extension in const ['ttf', 'otf']) {
        final file = File(
          '${directory.path}${Platform.pathSeparator}$family.$extension',
        );
        if (!await file.exists()) continue;
        if (await _readAndRegister(family, file.openRead, knownBytes: await file.length())) {
          return true;
        }
      }
    }
    return false;
  }

  Future<bool> _readAndRegister(
    String family,
    Stream<List<int>> Function() source, {
    int? knownBytes,
    File? destination,
  }) async {
    final available = _maxRegisteredBytes - _registeredBytes - _reservedBytes;
    final limit = knownBytes ?? (available < _maxFontBytes ? available : _maxFontBytes);
    if (limit <= 0 || limit > _maxFontBytes || limit > available) return false;
    // Reserve the full readable amount before awaiting the source. Concurrent
    // imports cannot allocate or register beyond the remaining engine budget.
    var reserved = limit;
    _reservedBytes += reserved;
    try {
      final bytes = await readBoundedStream(source(), maxBytes: limit);
      if (bytes.isEmpty) return false;
      _reservedBytes -= reserved - bytes.length;
      reserved = bytes.length;
      if (destination != null) {
        await destination.parent.create(recursive: true);
        await destination.writeAsBytes(bytes, flush: true);
      }
      await _register(family, bytes);
      _registeredBytes += bytes.length;
      _loaded.add(family);
      return true;
    } on BoundedDataLimitException {
      return false;
    } finally {
      _reservedBytes -= reserved;
    }
  }

  static Future<void> _registerFont(String family, Uint8List bytes) async {
    final loader = FontLoader(family);
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }
}
