import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/settings_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/plugins/plugin_language_pack.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_locale.dart';
import 'package:ffmpegpp_gui/theme/app_strings.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/option_menu_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class SettingsState extends AppState {
  @override
  Future<void> updateConfig(AppConfig Function(AppConfig) transform) async {
    transform(config);
    notifyListeners();
  }
}

PluginLanguagePack japanese() => PluginLanguagePack.fromJson({
  'kind': 'ffmpegpp.language',
  'schema_version': 1,
  'locale': 'ja',
  'name': '日本語',
  'strings': {'navProjects': 'プロジェクト', 'settingsTitle': '設定'},
});

void main() {
  tearDown(() {
    debugIsMobilePlatformOverride = null;
    PluginLanguageRegistry.instance.replace([]);
  });
  test('framework locales and unsupported locale fallbacks follow the language pack', () {
    PluginLanguageRegistry.instance.replace([
      japanese(),
      PluginLanguagePack.fromJson({
        'kind': 'ffmpegpp.language',
        'schema_version': 1,
        'locale': 'xx',
        'name': 'Custom RTL',
        'direction': 'rtl',
        'fallback': 'en',
        'strings': {'settingsTitle': 'Custom'},
      }),
    ]);
    expect(appWidgetLocale('ja').languageCode, 'ja');
    expect(appWidgetLocale('xx').languageCode, 'en');
    expect(appTextDirection('xx'), TextDirection.rtl);
  });

  testWidgets(
    'settings offer plugin languages and preserve explicit plugin override',
    (tester) async {
      debugIsMobilePlatformOverride = false;
      PluginLanguageRegistry.instance.replace([japanese()]);
      final state = SettingsState();
      state.config
        ..language = 'en'
        ..themePreset = AppThemePreset.miuix
        ..disableAnimations = true;
      addTearDown(state.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: AppTheme.light(themePreset: AppThemePreset.miuix),
            home: const Scaffold(body: SettingsPage()),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField).first, 'language');
      await tester.pumpAndSettle();
      final appMenu = find.byKey(const ValueKey('settings_language_menu'));
      await tester.ensureVisible(appMenu);
      await tester.tap(appMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('日本語').last);
      await tester.pumpAndSettle();
      expect(state.config.language, 'ja');
      expect(state.pluginLocale, 'ja');
      final pluginMenu = find.byKey(
        const ValueKey('settings_plugin_language_menu'),
      );
      await tester.ensureVisible(pluginMenu);
      await tester.tap(pluginMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('日本語').last);
      await tester.pumpAndSettle();
      expect(state.config.pluginLanguage, 'ja');
      await state.updateConfig((c) => c..language = 'en');
      await tester.pumpAndSettle();
      expect(state.pluginLocale, 'ja');
      await tester.ensureVisible(pluginMenu);
      await tester.tap(pluginMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Follow app language').last);
      await tester.pumpAndSettle();
      expect(state.config.pluginLanguage, isEmpty);
      expect(state.pluginLocale, 'en');
      PluginLanguageRegistry.instance.replace([]);
      state.notifyListeners();
      await tester.pumpAndSettle();
      expect(AppStrings.of('ja').settingsTitle, 'Settings');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('mobile language page exposes pack options at enlarged text', (
    tester,
  ) async {
    debugIsMobilePlatformOverride = true;
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    PluginLanguageRegistry.instance.replace([japanese()]);
    final state = SettingsState();
    state.config
      ..language = 'en'
      ..themePreset = AppThemePreset.miuix
      ..disableAnimations = true;
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.light(themePreset: AppThemePreset.miuix),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const Scaffold(body: SettingsPage()),
        ),
      ),
    );
    final options = find.byKey(
      const ValueKey('settings_language_pack_options'),
    );
    await tester.ensureVisible(options);
    await tester.tap(options);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings_plugin_language_menu')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings_manage_language_packs')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<OptionMenuBar<String>>(
            find.byKey(const ValueKey('settings_language_menu')),
          )
          .items
          .any((item) => item.value == 'ja'),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
