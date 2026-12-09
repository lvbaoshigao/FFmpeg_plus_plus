import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;

import '../plugins/plugin_language_pack.dart';

/// Standard controls use Flutter translations where available; custom locales
/// retain the pack's declared fallback and direction in the application shell.
Locale appWidgetLocale(String tag) {
  final registry = PluginLanguageRegistry.instance;
  final effective = registry.effectiveLocale(tag);
  final parts = effective.split('-');
  String? script;
  String? region;
  for (final part in parts.skip(1)) {
    if (part.length == 4 && RegExp(r'^[A-Za-z]+$').hasMatch(part)) {
      script = part;
    } else if ((part.length == 2 && RegExp(r'^[A-Za-z]+$').hasMatch(part)) ||
        (part.length == 3 && int.tryParse(part) != null)) {
      region = part;
    }
  }
  final locale = Locale.fromSubtags(
    languageCode: parts.first,
    scriptCode: script,
    countryCode: region,
  );
  return GlobalMaterialLocalizations.delegate.isSupported(locale)
      ? locale
      : Locale(registry.fallbackFor(effective));
}

TextDirection appTextDirection(String tag) =>
    PluginLanguageRegistry.instance.isRtl(tag)
    ? TextDirection.rtl
    : TextDirection.ltr;
