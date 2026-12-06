import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart' show AppConfig;
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/ai_credential_store.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/theme/app_theme_presets.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_lens_navbar.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('AppThemePreset migration', () {
    test('new preset id wins over conflicting legacy effects', () {
      final config = AppConfig.fromJson({
        'theme_preset': 'frosted',
        'mobile_theme': 'miuix',
        'glass_effect': 'liquid',
        'menu_style': 'gray',
        'card_opacity': 0.01,
        'glass_blur': 1.0,
      });

      expect(config.themePreset, AppThemePreset.frosted);
      expect(config.glassEffect, 'blur');
      expect(config.menuStyle, 'blur');
      expect(config.dropdownAppearance, 'frosted');
      expect(config.cardOpacity, 1.0);
      expect(config.glassBlur, 20.0);
      expect(config.mobileTheme, 'follow');
    });

    final legacyCases = <Map<String, dynamic>, AppThemePreset>{
      {'mobile_theme': 'miuix', 'glass_effect': 'liquid'}: AppThemePreset.miuix,
      {'mobile_visual_theme': 'miuix'}: AppThemePreset.miuix,
      {'glass_effect': 'liquid', 'card_style': 'flat'}:
          AppThemePreset.liquidGlass,
      {'glass_effect': 'blur'}: AppThemePreset.frosted,
      {'glass_effect': 'frosted'}: AppThemePreset.frosted,
      {'glass_effect': 'none'}: AppThemePreset.miuix,
      {'card_style': 'glass'}: AppThemePreset.liquidGlass,
      {'card_style': 'flat'}: AppThemePreset.miuix,
      {'menu_style': 'blur'}: AppThemePreset.frosted,
      {}: AppThemePreset.liquidGlass,
    };
    for (final entry in legacyCases.entries) {
      test('migrates ${entry.key} to ${entry.value.id}', () {
        final config = AppConfig.fromJson(entry.key);
        expect(config.themePreset, entry.value);
        expect(config.glassEffect, entry.value.glassEffect);
        expect(config.cardStyle, 'gray');
        expect(config.noCardGlass, isTrue);
      });
    }

    test('unknown preset falls back without losing unrelated settings', () {
      final config = AppConfig.fromJson({
        'theme_preset': 'futurePreset',
        'glass_effect': 'blur',
        'card_style': 42,
        'glass_blur': 'bad legacy value',
        'language': 'en',
        'font_size': 21.0,
      });
      expect(config.themePreset, AppThemePreset.frosted);
      expect(config.language, 'en');
      expect(config.fontSize, 21.0);
    });
  });

  test('a preset replaces all previous effect preferences in one mutation', () {
    final config =
        AppConfig(
            themePreset: AppThemePreset.miuix,
            darkMode: false,
            themeColor: 0xFF123456,
            themeColor2: 0xFF234567,
            useThemeColor: false,
            fontFamily: 'custom',
            fontSize: 22,
            backgroundImage: '/wallpaper.png',
            backgroundOpacity: 0.6,
            disableAnimations: true,
            useDynamicColor: true,
            navAutoHide: true,
            mobileNavPlacement: 'right',
          )
          ..cardStyle = 'liquid'
          ..menuStyle = 'gray'
          ..glassFollowTheme = true
          ..borderEnabled = true
          ..glassBlur = 30
          ..mobileNavLiquidGlassEnabled = true;

    expect(AppThemePreset.liquidGlass.applyTo(config), same(config));
    expect(config.themePreset, AppThemePreset.liquidGlass);
    expect(config.glassEffect, 'liquid');
    expect(config.menuStyle, 'liquid');
    expect(config.navStyle, 'liquid');
    expect(config.pillStyle, 'liquid');
    expect(config.dropdownAppearance, 'liquid');
    expect(config.selectionIndicatorStyle, 'liquid');
    expect(config.cardStyle, 'gray');
    expect(config.settingsGlassMode, 'solid');
    expect(config.mobileTheme, 'follow');
    expect(config.glassFollowTheme, isFalse);
    expect(config.borderEnabled, isFalse);
    expect(config.glassBlur, 16);
    expect(config.mobileNavLiquidGlassEnabled, isTrue);
    expect(config.darkMode, isFalse);
    expect(config.themeColor, 0xFF123456);
    expect(config.themeColor2, 0xFF234567);
    expect(config.useThemeColor, isFalse);
    expect(config.fontFamily, 'custom');
    expect(config.fontSize, 22);
    expect(config.backgroundImage, '/wallpaper.png');
    expect(config.backgroundOpacity, 0.6);
    expect(config.disableAnimations, isTrue);
    expect(config.useDynamicColor, isTrue);
    expect(config.navAutoHide, isTrue);
    expect(config.mobileNavPlacement, 'right');
  });

  for (final preset in AppThemePreset.values) {
    test('${preset.id} survives JSON persistence with the same appearance', () {
      final config = AppConfig(themePreset: preset, darkMode: false);
      final saved = jsonEncode(config.toJson());
      final reloaded = AppConfig.fromJson(
        jsonDecode(saved) as Map<String, dynamic>,
      );

      expect(reloaded.themePreset, preset);
      expect(reloaded.toJson(), config.toJson());
      expect(reloaded.toJson()['theme_preset'], preset.id);
      expect(preset.label(true), isNotEmpty);
      expect(preset.label(false), isNotEmpty);
      expect(preset.description(true), isNotEmpty);
      expect(preset.description(false), isNotEmpty);
    });
  }

  test('preset transitions keep rail selection materials aligned', () {
    final config = AppConfig();
    for (final (preset, expectedSelection) in [
      (AppThemePreset.liquidGlass, 'liquid'),
      (AppThemePreset.frosted, 'blur'),
      (AppThemePreset.miuix, 'theme'),
      (AppThemePreset.liquidGlass, 'liquid'),
    ]) {
      preset.applyTo(config);
      expect(
        LiquidGlassLensNavBar.selectionStyleOf(
          optIn: config.mobileNavLiquidGlassEnabled,
          navStyle: config.navStyle,
          indicatorStyle: config.selectionIndicatorStyle,
        ),
        expectedSelection,
        reason: preset.id,
      );
      expect(
        config.mobileNavLiquidGlassEnabled,
        preset == AppThemePreset.liquidGlass,
        reason: preset.id,
      );
    }
  });

  group('AppState theme persistence', () {
    late Directory directory;
    late ConfigService storage;
    late _ThemeAppState state;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('ffmpegpp-presets-');
      storage = ConfigService(
        credentialStore: _NoCredentials(),
        supportDirectory: () async => directory,
      );
      await storage.load();
      state = _ThemeAppState(storage);
    });

    tearDown(() async {
      await storage.flush();
      state.dispose();
      await directory.delete(recursive: true);
    });

    test(
      'one selection notifies a complete state and flushes it before return',
      () async {
        final observed = <(AppThemePreset, String, String)>[];
        state.addListener(() {
          observed.add((
            state.config.themePreset,
            state.config.glassEffect,
            state.config.dropdownAppearance,
          ));
        });

        await state.setThemePreset(AppThemePreset.frosted);

        expect(observed, [(AppThemePreset.frosted, 'blur', 'frosted')]);
        expect(storage.persistenceError, isNull);
        final savedFile = File('${directory.path}/ffmpegpp_gui/settings.json');
        final saved =
            jsonDecode(await savedFile.readAsString()) as Map<String, dynamic>;
        expect(saved['theme_preset'], 'frosted');
        expect(saved['glass_effect'], 'blur');
        expect(saved['dropdown_appearance'], 'frosted');

        final restarted = ConfigService(
          credentialStore: _NoCredentials(),
          supportDirectory: () async => directory,
        );
        addTearDown(restarted.dispose);
        await restarted.load();
        expect(restarted.config.toJson(), state.config.toJson());
      },
    );

    test('legacy independent writes cannot persist mixed effects', () async {
      await state.setThemePreset(AppThemePreset.frosted);
      await state.updateConfig(
        (config) => config
          ..glassEffect = 'liquid'
          ..dropdownAppearance = 'liquid'
          ..borderEnabled = true,
      );

      expect(state.config.themePreset, AppThemePreset.frosted);
      expect(state.config.glassEffect, 'blur');
      expect(state.config.dropdownAppearance, 'frosted');
      expect(state.config.borderEnabled, isFalse);
    });

    test(
      'software GPU fallback becomes solid once and allows later selection',
      () async {
        await state.updateConfig(
          (config) => config
            ..glassEffect = 'none'
            ..cardStyle = 'flat'
            ..navStyle = 'gray'
            ..pillStyle = 'gray'
            ..menuStyle = 'gray'
            ..glassAutoTuned = true,
        );

        expect(state.config.themePreset, AppThemePreset.miuix);
        expect(state.config.glassEffect, 'none');
        expect(state.config.dropdownAppearance, 'gray');
        expect(state.config.mobileTheme, 'miuix');

        await state.setThemePreset(AppThemePreset.liquidGlass);
        expect(state.config.themePreset, AppThemePreset.liquidGlass);
        expect(state.config.glassEffect, 'liquid');
        expect(state.config.glassAutoTuned, isTrue);
      },
    );
  });

  test(
    'direct preset selection and legacy mobile writes select full themes',
    () {
      final config = AppConfig()..themePreset = AppThemePreset.frosted;
      expect(config.glassEffect, 'blur');
      expect(config.menuStyle, 'blur');

      config.mobileTheme = 'miuix';
      expect(config.themePreset, AppThemePreset.miuix);
      expect(config.glassEffect, 'none');
      expect(config.menuStyle, 'gray');

      config.mobileTheme = 'follow';
      expect(config.themePreset, AppThemePreset.liquidGlass);
      expect(config.glassEffect, 'liquid');
    },
  );
}

// Keep persistence real while replacing only the unrelated secure-storage plugin.
class _NoCredentials extends AiCredentialStore {
  @override
  Future<void> restore(AppConfig config) async {}

  @override
  Future<bool> save(AppConfig config, {bool migrationOnly = false}) async =>
      true;
}

class _ThemeAppState extends AppState {
  _ThemeAppState(this._storage);

  final ConfigService _storage;

  @override
  ConfigService get configService => _storage;
}
