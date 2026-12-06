import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_control_style.dart';
import 'package:ffmpegpp_gui/theme/app_design_tokens.dart';
import 'package:ffmpegpp_gui/theme/app_neutral_surface.dart';
import 'package:ffmpegpp_gui/theme/app_surface_style.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/theme/mobile_visual_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:ffmpegpp_gui/widgets/app_dropdown.dart';
import 'package:ffmpegpp_gui/widgets/glass_panel.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:ffmpegpp_gui/widgets/option_menu_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _StyleState extends ChangeNotifier implements AppState {
  _StyleState(this.config);
  @override
  final AppConfig config;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _host(
  Widget child, {
  required AppState state,
  ThemeData? theme,
  bool highContrast = false,
  bool reducedMotion = false,
  double textScale = 1,
  TextDirection direction = TextDirection.ltr,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: theme ?? AppTheme.light(),
    builder: (context, navigator) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        highContrast: highContrast,
        disableAnimations: reducedMotion,
        textScaler: TextScaler.linear(textScale),
      ),
      child: Directionality(textDirection: direction, child: navigator!),
    ),
    home: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  setUp(() => debugIsMobilePlatformOverride = false);
  tearDown(() => debugIsMobilePlatformOverride = null);

  test('content cards and panels default to an opaque reading surface', () {
    const card = AppCard(style: SurfaceStyle.liquid, child: Text('Content'));
    const panel = GlassPanel(child: Text('Content'));
    expect(card.surfaceStyle, GlassSurfaceStyle.solid);
    expect(panel.surfaceStyle, GlassSurfaceStyle.solid);
    const floating = GlassPanel.floating(child: Text('Actions'));
    expect(floating.surfaceStyle, GlassSurfaceStyle.glass);
  });

  test('legacy effect names retain the shared material vocabulary', () {
    expect(SurfaceStyle.normalize('frosted'), SurfaceStyle.blur);
    expect(SurfaceStyle.normalize('none'), SurfaceStyle.theme);
    expect(const AppSurfaceTheme(effect: 'blur').menuAppearance, 'frosted');
  });

  for (final brightness in Brightness.values) {
    for (final preset in AppThemePreset.values) {
      test(
        'native controls share ${preset.name} roles in ${brightness.name}',
        () {
          final theme = brightness == Brightness.dark
              ? AppTheme.dark(themePreset: preset)
              : AppTheme.light(themePreset: preset);
          expect(
            theme.extension<AppSurfaceTheme>()!.effect,
            preset.glassEffect,
          );
          expect(
            theme.extension<MobileVisualTheme>()?.enabled ?? false,
            preset == AppThemePreset.miuix,
          );
          expect(
            theme.inputDecorationTheme.fillColor,
            theme.dropdownMenuTheme.inputDecorationTheme!.fillColor,
          );
          expect(
            theme.inputDecorationTheme.focusedBorder,
            theme.dropdownMenuTheme.inputDecorationTheme!.focusedBorder,
          );
          final menu = theme.menuTheme.style!.backgroundColor!.resolve({});
          expect(
            theme.dropdownMenuTheme.menuStyle!.backgroundColor!.resolve({}),
            menu,
          );
          expect(theme.popupMenuTheme.color, menu);
          final styles = [
            theme.textButtonTheme.style!,
            theme.iconButtonTheme.style!,
            theme.elevatedButtonTheme.style!,
            theme.filledButtonTheme.style!,
            theme.outlinedButtonTheme.style!,
            theme.menuButtonTheme.style!,
          ];
          for (final style in styles) {
            expect(
              style.minimumSize!.resolve({})!.height,
              greaterThanOrEqualTo(44),
            );
            expect(style.backgroundBuilder, isNotNull);
          }
          final expectedContent = preset == AppThemePreset.miuix
              ? AppNeutralSurface.card(brightness)
              : AppDesignTokens.content(brightness);
          expect(theme.cardTheme.color, expectedContent);
          expect(theme.cardTheme.color!.a, 1);
          for (final surface in [
            expectedContent,
            menu!,
            theme.inputDecorationTheme.fillColor!,
          ]) {
            final a = theme.colorScheme.onSurfaceVariant.computeLuminance();
            final b = surface.computeLuminance();
            final ratio = a > b
                ? (a + 0.05) / (b + 0.05)
                : (b + 0.05) / (a + 0.05);
            expect(ratio, greaterThanOrEqualTo(4.5));
          }
        },
      );
    }
  }

  testWidgets('reading cards stay opaque with legacy liquid preferences', (
    tester,
  ) async {
    final config = AppConfig()..settingsGlassMode = 'follow';
    final state = _StyleState(config);
    addTearDown(state.dispose);
    await tester.pumpWidget(
      _host(
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppCard(style: SurfaceStyle.liquid, child: Text('Readable card')),
            GlassPanel(child: Text('Readable panel')),
          ],
        ),
        state: state,
      ),
    );
    expect(find.text('Readable card'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final mode in ['high contrast', 'reduced motion']) {
    testWidgets('floating layers have an opaque fallback for $mode', (
      tester,
    ) async {
      final state = _StyleState(AppConfig());
      addTearDown(state.dispose);
      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const GlassPanel.floating(child: Text('Toolbar')),
                const MobileGlassPill(style: 'liquid', child: Text('Pill')),
                SizedBox(
                  width: 240,
                  child: optionMenuPanel(
                    context: context,
                    scheme: Theme.of(context).colorScheme,
                    appearance: 'liquid',
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('Menu'),
                    ),
                  ),
                ),
              ],
            ),
          ),
          state: state,
          highContrast: mode == 'high contrast',
          reducedMotion: mode == 'reduced motion',
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      final menuMaterial = tester.widget<Material>(
        find
            .ancestor(of: find.text('Menu'), matching: find.byType(Material))
            .first,
      );
      expect(menuMaterial.color!.a, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('pill actions retain 44px targets and an accessible label', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final state = _StyleState(AppConfig());
    addTearDown(state.dispose);
    var pressed = 0;
    await tester.pumpWidget(
      _host(
        MobileGlassPillAction(
          icon: Icons.add,
          tooltip: 'Add media',
          color: null,
          minTarget: 20,
          size: 20,
          onTap: () => pressed++,
        ),
        state: state,
      ),
    );
    final action = find.byType(MobileGlassPillAction);
    final size = tester.getSize(action);
    expect(size.width, greaterThanOrEqualTo(44));
    expect(size.height, greaterThanOrEqualTo(44));
    expect(find.bySemanticsLabel('Add media'), findsOneWidget);
    await tester.tap(action);
    await tester.pump();
    expect(pressed, 1);
    semantics.dispose();
  });

  testWidgets('dropdown supports large RTL text and keyboard selection', (
    tester,
  ) async {
    final state = _StyleState(AppConfig(themePreset: AppThemePreset.miuix));
    addTearDown(state.dispose);
    String? selected;
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 280,
          child: AppDropdown<String>(
            value: 'h264',
            items: const [
              AppDropdownItem('h264', 'H.264'),
              AppDropdownItem('hevc', 'HEVC'),
            ],
            onChanged: (value) => selected = value,
          ),
        ),
        state: state,
        theme: AppTheme.light(themePreset: AppThemePreset.miuix),
        textScale: 2,
        direction: TextDirection.rtl,
        reducedMotion: true,
      ),
    );
    expect(
      tester.getSize(find.byType(AppDropdown<String>)).height,
      greaterThanOrEqualTo(44),
    );
    await tester.tap(find.text('H.264'));
    await tester.pumpAndSettle();
    // First arrow reveals the current selection; the second moves to the next.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected, 'hevc');
    expect(tester.takeException(), isNull);
  });

  testWidgets('native button shows keyboard focus without another face', (
    tester,
  ) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    final state = _StyleState(AppConfig());
    addTearDown(state.dispose);
    await tester.pumpWidget(
      _host(
        FilledButton(
          focusNode: focus,
          onPressed: () {},
          child: const Text('Run'),
        ),
        state: state,
      ),
    );
    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is AppControlSurface && widget.focused && widget.overlay,
      ),
      findsOneWidget,
    );
    expect(find.byType(BackdropFilter), findsNothing);
  });
}
