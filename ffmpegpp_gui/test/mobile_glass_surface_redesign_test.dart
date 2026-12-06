import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_design_tokens.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:ffmpegpp_gui/widgets/glass_panel.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Widget _host(
  AppState state,
  Widget child, {
  bool highContrast = false,
  bool disableAnimations = false,
  bool dark = false,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        highContrast: highContrast,
        disableAnimations: disableAnimations || highContrast,
      ),
      child: child!,
    ),
    home: Scaffold(body: child),
  ),
);

BoxDecoration _surfaceFor(WidgetTester tester, String label) {
  final target = find.text(label);
  final face = tester.widget<glass.GlassContainer>(
    find
        .ancestor(of: target, matching: find.byType(glass.GlassContainer))
        .first,
  );
  final decoration = tester
      .widgetList<Container>(
        find.ancestor(of: target, matching: find.byType(Container)),
      )
      .map((container) => container.decoration)
      .whereType<BoxDecoration>()
      .firstWhere((decoration) => decoration.borderRadius != null);
  expect(
    glass.InheritedGlassSurfaceStyle.maybeOf(tester.element(target)),
    glass.GlassSurfaceStyle.solid,
  );
  return BoxDecoration(
    color: decoration.gradient == null ? face.color : null,
    gradient: decoration.gradient,
    borderRadius: decoration.borderRadius,
    border: decoration.border,
    boxShadow: decoration.boxShadow,
  );
}

void main() {
  test('legacy none value resolves to the theme surface', () {
    expect(SurfaceStyle.normalize('none'), SurfaceStyle.theme);
    expect(SurfaceStyle.normalize(SurfaceStyle.liquid), SurfaceStyle.liquid);
  });

  late AppState state;
  bool? previousMobileOverride;

  setUp(() {
    previousMobileOverride = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
    state = AppState()
      ..config.language = 'en'
      ..config.cardOpacity = 0.7
      ..config.glassBlur = 30
      ..config.glassHighlight = 1.6
      ..config.glassEdge = 2
      ..config.glassFollowTheme = true
      ..config.settingsGlassMode = 'follow'
      ..config.themeColor = 0xFF8D35B5
      ..config.themeColor2 = 0xFFFF8A00;
  });

  tearDown(() {
    state.dispose();
    debugIsMobilePlatformOverride = previousMobileOverride;
  });

  test('smoke tint keeps readable density and only a slight theme tint', () {
    final light = MobileSmokeGlassSurface.tint(
      brightness: Brightness.light,
      opacity: 0.7,
      tintScale: 1,
    );
    final dark = MobileSmokeGlassSurface.tint(
      brightness: Brightness.dark,
      opacity: 0.7,
      tintScale: 1,
    );
    final accented = MobileSmokeGlassSurface.tint(
      brightness: Brightness.light,
      opacity: 0.7,
      tintScale: 1,
      themeAccent: const Color(0xFF8D35B5),
    );
    final highContrast = MobileSmokeGlassSurface.tint(
      brightness: Brightness.light,
      opacity: 0.7,
      tintScale: 1,
      highContrast: true,
    );

    expect(light.a, greaterThanOrEqualTo(0.92));
    expect(dark.a, greaterThanOrEqualTo(219 / 255));
    expect(light.a, lessThan(1));
    expect(highContrast.a, 1);
    for (final shift in [16, 8, 0]) {
      final neutralChannel = (light.toARGB32() >> shift) & 0xff;
      final accentedChannel = (accented.toARGB32() >> shift) & 0xff;
      expect((neutralChannel - accentedChannel).abs(), lessThanOrEqualTo(16));
    }
  });

  testWidgets(
    'mobile liquid and blur content default to one opaque solid surface',
    (tester) async {
      final preferences = state.config.toJson();
      await tester.pumpWidget(
        _host(
          state,
          const Column(
            children: [
              AppCard(
                style: SurfaceStyle.liquid,
                radius: 18,
                padding: EdgeInsets.zero,
                child: Text('App card'),
              ),
              GlassPanel(
                style: SurfaceStyle.blur,
                radius: 18,
                padding: EdgeInsets.zero,
                child: Text('Glass panel'),
              ),
            ],
          ),
        ),
      );
      for (final label in ['App card', 'Glass panel']) {
        final surface = _surfaceFor(tester, label);
        expect(surface.color, AppDesignTokens.content(Brightness.light));
        expect(surface.color!.a, 1);
        expect(surface.gradient, isNull);
        expect(surface.boxShadow ?? const <BoxShadow>[], isEmpty);
        expect(surface.borderRadius, BorderRadius.circular(18));
      }
      expect(find.byType(MobileSmokeGlassSurface), findsNothing);
      expect(find.byType(glass.AdaptiveGlass), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(state.config.toJson(), preferences);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('dark-theme mobile content uses the same opaque reading role', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        state,
        const Column(
          children: [
            AppCard(style: SurfaceStyle.liquid, child: Text('Dark app card')),
            GlassPanel(style: SurfaceStyle.liquid, child: Text('Dark panel')),
          ],
        ),
        dark: true,
      ),
    );
    for (final label in ['Dark app card', 'Dark panel']) {
      final surface = _surfaceFor(tester, label);
      expect(surface.color, AppDesignTokens.content(Brightness.dark));
      expect(surface.color!.a, 1);
      expect(surface.gradient, isNull);
      expect(surface.boxShadow ?? const <BoxShadow>[], isEmpty);
    }
    expect(find.byType(MobileSmokeGlassSurface), findsNothing);
    expect(find.byType(glass.AdaptiveGlass), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('mobile glass skips backdrop work at zero blur', (tester) async {
    state.config.glassBlur = 0;
    await tester.pumpWidget(
      _host(
        state,
        const Column(
          children: [
            AppCard(style: SurfaceStyle.liquid, child: Text('App card')),
            GlassPanel(style: SurfaceStyle.liquid, child: Text('Glass panel')),
          ],
        ),
      ),
    );

    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion skips mobile glass backdrop work', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        state,
        const AppCard(
          style: SurfaceStyle.liquid,
          child: Text('Reduced motion'),
        ),
        disableAnimations: true,
      ),
    );

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
    expect(find.text('Reduced motion'), findsOneWidget);
  });

  testWidgets('high contrast skips blur and prioritizes opaque readability', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        state,
        const Column(
          children: [
            AppCard(style: SurfaceStyle.liquid, child: Text('App card')),
            GlassPanel(style: SurfaceStyle.liquid, child: Text('Glass panel')),
          ],
        ),
        highContrast: true,
      ),
    );

    expect(find.byType(BackdropFilter), findsNothing);
    final appCard = _surfaceFor(tester, 'App card');
    final panel = _surfaceFor(tester, 'Glass panel');
    expect(appCard.color!.a, 1);
    expect(panel.color, appCard.color);
    expect(appCard.gradient, isNull);
  });

  testWidgets('solid, theme, and gray settings keep opaque semantics', (
    tester,
  ) async {
    state.config.settingsGlassMode = 'solid';
    await tester.pumpWidget(
      _host(
        state,
        const Column(
          children: [
            AppCard(style: SurfaceStyle.liquid, child: Text('No glass')),
            AppCard(style: SurfaceStyle.theme, child: Text('Theme style')),
            AppCard(style: SurfaceStyle.gray, child: Text('Gray style')),
            AppCard(style: 'none', child: Text('Legacy none card')),
            GlassPanel(
              style: SurfaceStyle.liquid,
              child: Text('No glass panel'),
            ),
          ],
        ),
      ),
    );

    expect(find.byType(BackdropFilter), findsNothing);
    final noGlass = _surfaceFor(tester, 'No glass');
    expect(noGlass.color, AppDesignTokens.content(Brightness.light));
    expect(noGlass.gradient, isNull);
    final panel = _surfaceFor(tester, 'No glass panel');
    expect(panel.color, noGlass.color);
    expect(panel.gradient, isNull);
    expect(_surfaceFor(tester, 'Theme style').gradient, isNotNull);
    expect(_surfaceFor(tester, 'Gray style').color!.a, 1);
    expect(_surfaceFor(tester, 'Gray style').gradient, isNull);
    expect(find.text('Legacy none card'), findsOneWidget);
    expect(_surfaceFor(tester, 'Legacy none card').gradient, isNotNull);
    expect(
      _surfaceFor(
        tester,
        'Theme style',
      ).gradient!.colors.every((c) => c.a == 1),
      isTrue,
    );
    expect(find.byType(MobileSmokeGlassSurface), findsNothing);
  });

  testWidgets(
    'legacy none surface style resolves to an opaque mobile surface',
    (tester) async {
      for (final second in [-1, 0xFFFF8A00]) {
        state.config.themeColor2 = second;
        final preferences = state.config.toJson();
        await tester.pumpWidget(
          _host(
            state,
            Column(
              key: ValueKey(second),
              children: const [
                GlassPanel(style: 'none', child: Text('Legacy none')),
                GlassPanel(style: 'theme', child: Text('Theme equivalent')),
              ],
            ),
          ),
        );

        expect(find.text('Legacy none'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(MobileGlassSurface), findsNothing);
        final legacy = _surfaceFor(tester, 'Legacy none');
        final equivalent = _surfaceFor(tester, 'Theme equivalent');
        expect(legacy.color, equivalent.color);
        expect(legacy.gradient, equivalent.gradient);
        final scheme = Theme.of(tester.element(find.text('Legacy none')))
            .colorScheme;
        if (second < 0) {
          expect(legacy.gradient, isNull);
          expect(
            legacy.color,
            // The opaque solid face stores 8-bit channels via withAlpha(255).
            harmonizedAccent(scheme, state.config.themeTone).withAlpha(255),
          );
          expect(legacy.color!.a, 1);
        } else {
          expect(legacy.color, isNull);
          expect(
            legacy.gradient!.colors,
            harmonizedAccentGradient(
              scheme,
              [Color(state.config.themeColor), Color(second)],
              state.config.themeTone,
            ).map((color) => color.withAlpha(255)).toList(),
          );
          expect(
            legacy.gradient!.colors.every((color) => color.a == 1),
            isTrue,
          );
        }
        expect(state.config.toJson(), preferences);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
