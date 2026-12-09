import 'dart:convert';

import 'plugin_manifest.dart';

/// Data-only translations. Keys are the public AppStrings getter names.
final class PluginLanguagePack {
  const PluginLanguagePack._(
    this.locale,
    this.name,
    this.fallback,
    this.direction,
    this.strings,
  );

  factory PluginLanguagePack.fromJson(Map<String, dynamic> json) {
    const keys = {
      'kind',
      'schema_version',
      'locale',
      'name',
      'fallback',
      'direction',
      'strings',
    };
    if (json.keys.any((key) => !keys.contains(key)) ||
        json['kind'] != 'ffmpegpp.language' ||
        json['schema_version'] is! int ||
        json['schema_version'] != 1) {
      throw const FormatException('Invalid language pack envelope.');
    }
    final locale = normalizePluginLocale(_text(json['locale'], 63));
    final name = _text(json['name'], 120);
    final fallback = json['fallback'] ?? 'en';
    if (fallback != 'en' && fallback != 'zh') {
      throw const FormatException('Language fallback must be en or zh.');
    }
    final direction =
        json['direction'] ??
        (const {
              'ar',
              'fa',
              'he',
              'ur',
              'ps',
              'dv',
              'yi',
            }.contains(locale.split('-').first)
            ? 'rtl'
            : 'ltr');
    if (direction != 'ltr' && direction != 'rtl') {
      throw const FormatException('Language direction must be ltr or rtl.');
    }
    final raw = json['strings'];
    if (raw is! Map<String, dynamic> || raw.isEmpty || raw.length > 4096) {
      throw const FormatException(
        'Language strings must contain 1 to 4096 entries.',
      );
    }
    final strings = <String, String>{};
    for (final entry in raw.entries) {
      if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,127}$').hasMatch(entry.key) ||
          entry.value is! String ||
          (entry.value as String).length > 8192 ||
          (entry.value as String).contains(String.fromCharCode(0))) {
        throw const FormatException(
          'Invalid language translation key or text.',
        );
      }
      strings[entry.key] = entry.value as String;
    }
    if (utf8.encode(jsonEncode(strings)).length > 192 * 1024) {
      throw const FormatException('Language strings exceed 192 KiB.');
    }
    return PluginLanguagePack._(
      locale,
      name,
      fallback as String,
      direction as String,
      Map.unmodifiable(strings),
    );
  }

  final String locale;
  final String name;
  final String fallback;
  final String direction;
  final Map<String, String> strings;

  Map<String, dynamic> toJson() => {
    'kind': 'ffmpegpp.language',
    'schema_version': 1,
    'locale': locale,
    'name': name,
    'fallback': fallback,
    'direction': direction,
    'strings': Map<String, String>.of(strings),
  };

  static String _text(Object? value, int max) {
    if (value is! String ||
        value.trim().isEmpty ||
        value.length > max ||
        value.contains(String.fromCharCode(0))) {
      throw const FormatException('Invalid language declaration text.');
    }
    return value;
  }
}

/// Rebuilt from active, validated plugins; disabling a plugin removes its texts.
/// Stable plugin ordering makes conflicts deterministic without merging packages.
final class PluginLanguageRegistry {
  PluginLanguageRegistry();
  static final instance = PluginLanguageRegistry();
  Map<String, PluginLanguagePack> _packs = const {};
  int revision = 0;

  List<PluginLanguagePack> get packs => List.unmodifiable(_packs.values);
  Map<String, String> get options => {
    'zh': '简体中文',
    'en': 'English',
    for (final pack in packs)
      if (pack.locale != 'zh' && pack.locale != 'en') pack.locale: pack.name,
  };

  void replace(Iterable<PluginLanguagePack> packs) {
    final next = <String, PluginLanguagePack>{};
    for (final pack in packs) {
      next.putIfAbsent(pack.locale, () => pack);
    }
    if (jsonEncode(next.map((key, value) => MapEntry(key, value.toJson()))) ==
        jsonEncode(_packs.map((key, value) => MapEntry(key, value.toJson())))) {
      return;
    }
    _packs = Map.unmodifiable(next);
    revision++;
  }

  String effectiveLocale(String requested) {
    final locale = _normalize(requested);
    if (locale == 'zh' || locale == 'en' || _packs.containsKey(locale)) {
      return locale;
    }
    for (final candidate in _parents(locale)) {
      if (_packs.containsKey(candidate) ||
          candidate == 'zh' ||
          candidate == 'en') {
        return candidate;
      }
    }
    return 'en';
  }

  PluginLanguagePack? packFor(String locale) {
    for (final candidate in _parents(_normalize(locale))) {
      final pack = _packs[candidate];
      if (pack != null) return pack;
    }
    return null;
  }

  /// Only the active locale chain crosses detached-window boundaries.
  List<Map<String, dynamic>> snapshotFor(String locale) => [
    for (final candidate in _parents(_normalize(locale)))
      if (_packs[candidate] case final pack?) pack.toJson(),
  ];

  String fallbackFor(String locale) =>
      packFor(locale)?.fallback ??
      (_normalize(locale).split('-').first == 'zh' ? 'zh' : 'en');
  bool isRtl(String locale) => packFor(locale)?.direction == 'rtl';
  String resolve(String locale, String key, String fallback) {
    for (final candidate in _parents(_normalize(locale))) {
      final text = _packs[candidate]?.strings[key];
      if (text != null) return text;
    }
    return fallback;
  }

  static String _normalize(String locale) {
    try {
      return normalizePluginLocale(locale);
    } on FormatException {
      return 'en';
    }
  }

  static Iterable<String> _parents(String locale) sync* {
    while (true) {
      yield locale;
      final at = locale.lastIndexOf('-');
      if (at < 0) break;
      locale = locale.substring(0, at);
    }
  }
}
