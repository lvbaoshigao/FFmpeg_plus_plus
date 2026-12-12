import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_contributions.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/ai_credential_store.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:flutter_test/flutter_test.dart';

PluginThemePreset _theme(
  Map<String, dynamic> values, {
  Object name = 'Theme',
}) => PluginThemePreset.fromJson({
  'kind': 'ffmpegpp.theme',
  'schema_version': 1,
  'id': 'test-theme',
  'name': name,
  'values': values,
});

class _NoCredentials extends AiCredentialStore {
  @override
  Future<void> restore(AppConfig config) async {}

  @override
  Future<bool> save(AppConfig config, {bool migrationOnly = false}) async =>
      true;
}

class _PersistentAppearanceState extends AppState {
  _PersistentAppearanceState(this._storage);

  final ConfigService _storage;

  @override
  ConfigService get configService => _storage;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('actual settings storage retains canvas colors after state updates and reload', () async {
    final directory = await Directory.systemTemp.createTemp(
      'ffmpegpp-canvas-settings-',
    );
    final storage = ConfigService(
      credentialStore: _NoCredentials(),
      supportDirectory: () async => directory,
    );
    final state = _PersistentAppearanceState(storage);
    try {
      await storage.load();
      final file = File('${directory.path}/ffmpegpp_gui/settings.json');
      for (final background in ['gray', 'white', 'black', 'global']) {
        await state.updateConfigAndFlush(
          (config) => config..canvasBg = background,
        );
        expect(storage.persistenceError, isNull);
        expect(
          (jsonDecode(await file.readAsString()) as Map)['canvas_bg'],
          background,
        );
        for (final preset in AppThemePreset.values) {
          await state.setThemePreset(preset);
          final reloaded = ConfigService(
            credentialStore: _NoCredentials(),
            supportDirectory: () async => directory,
          );
          try {
            await reloaded.load();
            expect(reloaded.persistenceError, isNull);
            expect(reloaded.config.canvasBg, background);
            expect(reloaded.config.themePreset, preset);
          } finally {
            reloaded.dispose();
          }
        }
      }
    } finally {
      await storage.flush();
      state.dispose();
      await directory.delete(recursive: true);
    }
  });

  for (final background in ['global', 'gray', 'white', 'black']) {
    test('canvas background $background survives reload and theme changes', () {
      final config = AppConfig(canvasBg: background);
      expect(config.canvasBg, background);
      for (final preset in AppThemePreset.values) {
        preset.applyTo(config);
        expect(config.canvasBg, background);
        expect(AppConfig.fromJson(config.toJson()).canvasBg, background);
      }
    });
  }

  test('invalid canvas backgrounds use the transparent default', () {
    for (final value in [null, '', 'invalid', 42, true]) {
      expect(AppConfig.fromJson({'canvas_bg': value}).canvasBg, 'global');
    }
    expect(AppConfig.fromJson({'canvas_bg': 'transparent'}).canvasBg, 'global');
  });

  test(
    'complete appearance preferences survive host normalization and reload',
    () {
      final theme = _theme({
        // Put the preset last to catch map-order-dependent resets.
        'card_material': 'transparentLiquidGlass',
        'dark_mode': false,
        'theme_color': '#FF245678',
        'theme_color2': '#FF876543',
        'use_theme_color': true,
        'background_opacity': 0.35,
        'font_family': 'Example Font',
        'font_size': 22,
        'font_weight_index': 4,
        'disable_animations': true,
        'use_dynamic_color': true,
        'nav_auto_hide': true,
        'mobile_nav_placement': 'right',
        'mobile_nav_hide_labels': true,
        'mobile_bottom_action_side': 'left',
        'theme_preset': 'frosted',
      });
      final config = theme.applyTo(AppConfig());
      config.themePreset.applyTo(config); // AppState's persistence boundary.
      final restored = AppConfig.fromJson(config.toJson());
      expect(restored.themePreset, AppThemePreset.frosted);
      expect(restored.cardMaterial, CardMaterial.transparentLiquidGlass);
      expect(restored.darkMode, isFalse);
      expect(restored.themeColor, 0xFF245678);
      expect(restored.themeColor2, 0xFF876543);
      expect(restored.useThemeColor, isTrue);
      expect(restored.backgroundOpacity, 0.35);
      expect(restored.fontFamily, 'Example Font');
      expect(restored.fontSize, 22);
      expect(restored.fontWeightIndex, 4);
      expect(restored.disableAnimations, isTrue);
      expect(restored.useDynamicColor, isTrue);
      expect(restored.navAutoHide, isTrue);
      expect(restored.mobileNavPlacement, 'right');
      expect(restored.mobileNavHideLabels, isTrue);
      expect(restored.mobileBottomActionSide, 'left');
      expect(restored.glassEffect, 'blur');
      expect(restored.navStyle, 'blur');
      expect(restored.glassBlur, 20);
      expect(PluginThemePreset.fromJson(theme.toJson()).values, theme.values);
    },
  );

  test(
    'legacy surfaces become an explicit preset and independent card material',
    () {
      final theme = _theme({
        'glass_effect': 'blur',
        'card_style': 'gray',
        'settings_glass_mode': 'solid',
        'glass_blur': 29,
        'glass_clarity': 0.9,
        'border_enabled': true,
      });
      expect(theme.values['theme_preset'], 'frosted');
      expect(theme.values['card_material'], 'solid');
      expect(theme.values.containsKey('glass_blur'), isFalse);
      final notes = {
        for (final change in theme.normalizations) change.field: change,
      };
      expect(notes['theme_preset']!.after, 'frosted');
      expect(notes['glass_blur']!.before, 29);
      expect(notes['glass_blur']!.after, 20);
      expect(notes['border_enabled']!.after, isFalse);
      final config = theme.applyTo(
        AppConfig(themePreset: AppThemePreset.miuix),
      );
      config.themePreset.applyTo(config);
      expect(config.themePreset, AppThemePreset.frosted);
      expect(config.cardMaterial, CardMaterial.solid);
      expect(config.glassBlur, 20);
      expect(config.borderEnabled, isFalse);
      final reloaded = AppConfig.fromJson(config.toJson());
      expect(reloaded.themePreset, config.themePreset);
      expect(reloaded.cardMaterial, config.cardMaterial);
    },
  );

  test(
    'explicit preset wins over conflicting legacy controls and mobile overlay',
    () {
      final theme = _theme({
        'theme_preset': 'liquidGlass',
        'mobile_theme': 'miuix',
        'glass_effect': 'none',
        'card_style': 'blur',
        'card_material': 'solid',
        'nav_style': 'gray',
      });
      final config = theme.applyTo(
        AppConfig(themePreset: AppThemePreset.miuix),
      );
      expect(config.themePreset, AppThemePreset.liquidGlass);
      expect(config.cardMaterial, CardMaterial.solid);
      expect(config.navStyle, 'liquid');
      expect(config.mobileTheme, 'follow');
      expect(
        theme.normalizations.map((change) => change.field),
        containsAll([
          'mobile_theme',
          'glass_effect',
          'card_style',
          'nav_style',
        ]),
      );
    },
  );

  test(
    'legacy dropdown-only declarations select a complete matching preset',
    () {
      final config = _theme({'dropdown_appearance': 'frosted'})
          .applyTo(AppConfig());
      expect(config.themePreset, AppThemePreset.frosted);
      expect(config.dropdownAppearance, 'frosted');
      expect(config.navStyle, 'blur');
    },
  );

  test(
    'accent-only themes preserve the existing preset and card preference',
    () {
      final config = AppConfig(
        themePreset: AppThemePreset.miuix,
        cardMaterial: CardMaterial.frosted,
      );
      _theme({'theme_color': '#FF336699', 'theme_color2': null})
          .applyTo(config);
      expect(config.themePreset, AppThemePreset.miuix);
      expect(config.cardMaterial, CardMaterial.frosted);
      expect(config.themeColor2, -1);
    },
  );

  test(
    'preview reports final persistent changes without mutating the source',
    () {
      final original = AppConfig(themePreset: AppThemePreset.miuix);
      final before = original.toJson();
      final theme = _theme({
        'glass_effect': 'blur',
        'glass_blur': 29,
        'font_weight_index': 3,
      });
      final changes = theme.preview(original);
      expect(original.toJson(), before);
      final actual = theme.applyTo(AppConfig.fromJson(before));
      actual.themePreset.applyTo(actual);
      final serialized = AppConfig.fromJson(actual.toJson()).toJson();
      for (final change in changes) {
        expect(change.before, before[change.field], reason: change.field);
        expect(change.after, serialized[change.field], reason: change.field);
      }
      expect(changes.map((change) => change.field), contains('theme_preset'));
      expect(
        changes.singleWhere((change) => change.field == 'glass_blur').after,
        20,
      );
      expect(
        changes.singleWhere((change) => change.field == 'font_weight').after,
        3,
      );
    },
  );

  test(
    'font weight alias is canonical and conflicting values are rejected',
    () {
      final theme = _theme({'font_weight': 2});
      expect(theme.values, {'font_weight_index': 2});
      expect(theme.applyTo(AppConfig()).fontWeightIndex, 2);
      expect(
        () => _theme({'font_weight': 2, 'font_weight_index': 3}),
        throwsFormatException,
      );
      expect(_theme({'font_weight': 2, 'font_weight_index': 2}).values, {
        'font_weight_index': 2,
      });
    },
  );

  test('range, type, enum and unsupported settings are rejected', () {
    for (final values in <Map<String, dynamic>>[
      {'font_size': 11.99},
      {'font_size': 24.01},
      {'font_size': double.nan},
      {'font_weight_index': -1},
      {'font_weight_index': 5},
      {'font_weight_index': 1.5},
      {'disable_animations': 'true'},
      {'dark_mode': 1},
      {'theme_preset': 'custom'},
      {'card_material': 'blur'},
      {'mobile_nav_placement': 'top'},
      {'mobile_bottom_action_side': 'auto'},
      {'font_family': ''},
      {'font_family': 'x' * 121},
      {'ffmpeg_path': '/untrusted/ffmpeg'},
    ]) {
      expect(() => _theme(values), throwsFormatException, reason: '$values');
    }
    for (final size in [12, 24]) {
      expect(_theme({'font_size': size}).applyTo(AppConfig()).fontSize, size);
    }
  });

  test(
    'contribution names support locale parents, English and stable fallback',
    () {
      final theme = _theme(
        {'dark_mode': true},
        name: {'en': 'English', 'zh': '中文', 'zh_Hant': '繁體', 'JA-jp': '日本語'},
      );
      expect(theme.displayName('ZH-hant-TW'), '繁體');
      expect(theme.displayName('zh-CN'), '中文');
      expect(theme.displayName('ja_JP'), '日本語');
      expect(theme.displayName('de-DE'), 'English');
      expect(theme.displayName('invalid locale'), 'English');
      expect(
        PluginThemePreset.fromJson(theme.toJson()).displayName('zh-Hant-HK'),
        '繁體',
      );
      expect(
        _theme({'dark_mode': true}, name: {'ja': '日本語'}).displayName('fr'),
        '日本語',
      );
      expect(
        () =>
            _theme({'dark_mode': true}, name: {'zh-Hant': '一', 'ZH_hant': '二'}),
        throwsFormatException,
      );
      expect(
        () => _theme({'dark_mode': true}, name: {'en\n': 'Invalid locale'}),
        throwsFormatException,
      );
      expect(
        () => _theme({'dark_mode': true}, name: {'../en': 'invalid'}),
        throwsFormatException,
      );
    },
  );
}
