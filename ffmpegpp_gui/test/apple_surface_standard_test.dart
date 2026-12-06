import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_design_tokens.dart';
import 'package:ffmpegpp_gui/theme/app_neutral_surface.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/theme/mobile_ui.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:ffmpegpp_gui/widgets/glass_panel.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

double _contrast(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  return a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
}

Widget _host(
  AppState state,
  Widget child, {
  bool dark = false,
  bool highContrast = false,
  bool reduceTransparency = false,
  double textScale = 1,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: dark ? AppTheme.dark() : AppTheme.light(),
    builder: (context, navigator) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        highContrast: highContrast,
        textScaler: TextScaler.linear(textScale),
      ),
      child: glass.GlassAccessibilityScope(
        reduceTransparency: highContrast || reduceTransparency,
        child: navigator!,
      ),
    ),
    home: Scaffold(body: child),
  ),
);

void main() {
  bool? previousMobile;
  late AppState state;

  setUp(() {
    previousMobile = debugIsMobilePlatformOverride;
    state = AppState()
      ..config.cardOpacity = 0
      ..config.glassFollowTheme = true
      ..config.themeColor = 0xFF8D35B5
      ..config.themeColor2 = 0xFFFF8A00;
  });

  tearDown(() {
    debugIsMobilePlatformOverride = previousMobile;
    state.dispose();
  });

  test('primary and secondary content roles meet AA in both appearances', () {
    for (final brightness in Brightness.values) {
      for (final surface in [
        AppDesignTokens.page(brightness),
        AppDesignTokens.content(brightness),
        AppDesignTokens.contentHigh(brightness),
        AppDesignTokens.input(brightness),
        AppNeutralSurface.card(brightness),
        AppNeutralSurface.cardHigh(brightness),
      ]) {
        expect(surface.a, 1);
        for (final foreground in [
          AppDesignTokens.primaryText(brightness),
          AppDesignTokens.secondaryText(brightness),
        ]) {
          expect(_contrast(foreground, surface), greaterThanOrEqualTo(4.5));
        }
      }
    }
  });

  test('opt-in light frost preserves AA at the transparency limits', () {
    final foregrounds = [
      AppDesignTokens.primaryText(Brightness.light),
      AppDesignTokens.secondaryText(Brightness.light),
    ];
    for (final accent in [Colors.black, Colors.purple, Colors.white]) {
      for (final opacity in [0.0, 0.1, 0.7, 1.0]) {
        for (final scale in [0.0, 0.1, 1.0, 4.0]) {
          final tint = MobileSmokeGlassSurface.tint(
            brightness: Brightness.light,
            opacity: opacity,
            tintScale: scale,
            themeAccent: accent,
          );
          expect(tint.a, greaterThanOrEqualTo(0.92));
          expect(tint.a, lessThan(1));
          for (final backdrop in [Colors.black, Colors.white]) {
            final surface = Color.alphaBlend(tint, backdrop);
            for (final foreground in foregrounds) {
              expect(
                _contrast(foreground, surface),
                greaterThanOrEqualTo(4.5),
                reason: 'accent=$accent opacity=$opacity clarityScale=$scale',
              );
            }
          }
        }
      }
    }
    final airy = MobileSmokeGlassSurface.tint(
      brightness: Brightness.light,
      opacity: 0,
      tintScale: 0,
    );
    final dense = MobileSmokeGlassSurface.tint(
      brightness: Brightness.light,
      opacity: 1,
      tintScale: 4,
    );
    expect(dense.a, greaterThan(airy.a));
    expect(
      MobileSmokeGlassSurface.tint(
        brightness: Brightness.dark,
        opacity: 0.7,
        tintScale: 1,
      ),
      const Color(0xFF303234).withValues(alpha: 0.88),
    );
  });

  test('neutral surfaces preserve seed, Monet and font customization', () {
    for (final dark in [false, true]) {
      final custom = dark
          ? AppTheme.dark(
              seedColor: 0xFF8D35B5,
              fontFamily: 'TestFont',
              fontWeight: 500,
              fontSize: 24,
            )
          : AppTheme.light(
              seedColor: 0xFF8D35B5,
              fontFamily: 'TestFont',
              fontWeight: 500,
              fontSize: 24,
            );
      final monet = dark
          ? AppTheme.dark(dynamicSeed: 0xFF8D35B5)
          : AppTheme.light(dynamicSeed: 0xFF8D35B5);
      final otherSeed = dark
          ? AppTheme.dark(seedColor: 0xFF006644)
          : AppTheme.light(seedColor: 0xFF006644);
      expect(custom.colorScheme.primary, monet.colorScheme.primary);
      expect(custom.colorScheme.primary, isNot(otherSeed.colorScheme.primary));
      expect(custom.colorScheme.surface, otherSeed.colorScheme.surface);
      expect(custom.textTheme.bodyMedium!.fontFamily, 'TestFont');
      expect(custom.textTheme.bodyMedium!.fontWeight, FontWeight.w500);
      // app.dart applies user/system text scaling once, not again in ThemeData.
      expect(custom.textTheme.bodyMedium!.fontSize, 14);
      expect(custom.textTheme.titleMedium!.fontWeight, FontWeight.w600);
      expect(custom.cardTheme.color!.a, 1);
      expect(custom.inputDecorationTheme.fillColor!.a, 1);
      expect(custom.cardTheme.surfaceTintColor, Colors.transparent);
    }
  });

  test('default modal themes are opaque for every saved material choice', () {
    for (final brightness in Brightness.values) {
      for (final effect in ['liquid', 'blur', 'none', 'theme', 'gray']) {
        final theme = brightness == Brightness.dark
            ? AppTheme.dark(glassEffect: effect)
            : AppTheme.light(glassEffect: effect);
        for (final surface in [
          theme.dialogTheme.backgroundColor!,
          theme.datePickerTheme.backgroundColor!,
          theme.datePickerTheme.headerBackgroundColor!,
          theme.timePickerTheme.backgroundColor!,
          theme.bottomSheetTheme.backgroundColor!,
          theme.popupMenuTheme.color!,
        ]) {
          expect(surface, AppDesignTokens.contentHigh(brightness));
          expect(surface.a, 1);
        }
        expect(
          theme.dropdownMenuTheme.menuStyle!.backgroundColor!.resolve({})!.a,
          1,
        );
      }
    }
  });

  test(
    'mobile theme defaults and shared tokens retain comfortable targets',
    () {
      debugIsMobilePlatformOverride = true;
      final theme = AppTheme.light();
      for (final style in [
        theme.textButtonTheme.style!,
        theme.iconButtonTheme.style!,
        theme.filledButtonTheme.style!,
        theme.outlinedButtonTheme.style!,
      ]) {
        final size = style.minimumSize!.resolve({});
        expect(size!.height, greaterThanOrEqualTo(44));
        expect(size.width, greaterThanOrEqualTo(44));
      }
      expect(theme.inputDecorationTheme.constraints!.minHeight, 44);
      expect(MobileUi.actionButtonSize, greaterThanOrEqualTo(44));
      expect(MobileUi.pagePaddingH, AppDesignTokens.spacing16);
      expect(MobileUi.subPagePaddingH, AppDesignTokens.spacing16);
    },
  );

  for (final mobile in [false, true]) {
    for (final dark in [false, true]) {
      for (final style in [SurfaceStyle.liquid, SurfaceStyle.blur]) {
        testWidgets(
          'content is explicitly solid: mobile=$mobile dark=$dark style=$style',
          (tester) async {
            debugIsMobilePlatformOverride = mobile;
            final scopes = <glass.GlassSurfaceStyle?>[];
            Widget probe(String label) => Builder(
              builder: (context) {
                scopes.add(glass.InheritedGlassSurfaceStyle.maybeOf(context));
                return Text(label);
              },
            );
            final before = state.config.toJson();
            await tester.pumpWidget(
              _host(
                state,
                Column(
                  children: [
                    AppCard(style: style, child: probe('Card content')),
                    GlassPanel(style: style, child: probe('Panel content')),
                  ],
                ),
                dark: dark,
              ),
            );
            final brightness = dark ? Brightness.dark : Brightness.light;
            final containers = tester.widgetList<glass.GlassContainer>(
              find.byType(glass.GlassContainer),
            );
            expect(containers, hasLength(2));
            expect(
              containers.every(
                (container) =>
                    container.color == AppDesignTokens.content(brightness),
              ),
              isTrue,
            );
            expect(scopes, isNotEmpty);
            expect(
              scopes.every((s) => s == glass.GlassSurfaceStyle.solid),
              isTrue,
            );
            expect(find.byType(BackdropFilter), findsNothing);
            expect(find.byType(glass.AdaptiveGlass), findsNothing);
            expect(find.byType(LiquidGlassBackdrop), findsNothing);
            expect(state.config.toJson(), before);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('explicit theme gradients and gray choices remain opaque', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        state,
        const Column(
          children: [
            AppCard(style: SurfaceStyle.theme, child: Text('Theme')),
            AppCard(style: SurfaceStyle.gray, child: Text('Gray')),
            GlassPanel(style: SurfaceStyle.theme, child: Text('Theme panel')),
            GlassPanel(style: SurfaceStyle.gray, child: Text('Gray panel')),
          ],
        ),
      ),
    );
    final gradients = tester
        .widgetList<Container>(find.byType(Container))
        .map((container) => container.decoration)
        .whereType<BoxDecoration>()
        .map((decoration) => decoration.gradient)
        .whereType<LinearGradient>();
    expect(gradients, hasLength(2));
    expect(gradients.every((g) => g.colors.every((c) => c.a == 1)), isTrue);
    final cards = tester.widgetList<glass.GlassContainer>(
      find.byType(glass.GlassContainer),
    );
    expect(
      cards.where(
        (card) => card.color == AppNeutralSurface.card(Brightness.light),
      ),
      hasLength(2),
    );
    expect(find.byType(BackdropFilter), findsNothing);
  });

  for (final highContrast in [false, true]) {
    testWidgets(
      'floating glass uses opaque fallback for accessibility: contrast=$highContrast',
      (tester) async {
        final scopes = <glass.GlassSurfaceStyle?>[];
        Widget probe() => Builder(
          builder: (context) {
            scopes.add(glass.InheritedGlassSurfaceStyle.maybeOf(context));
            return const Text('Accessible content');
          },
        );
        await tester.pumpWidget(
          _host(
            state,
            Column(
              children: [
                AppCard(
                  style: SurfaceStyle.liquid,
                  surfaceStyle: glass.GlassSurfaceStyle.glass,
                  child: probe(),
                ),
                GlassPanel.floating(style: SurfaceStyle.liquid, child: probe()),
              ],
            ),
            highContrast: highContrast,
            reduceTransparency: true,
          ),
        );
        expect(scopes.every((s) => s == glass.GlassSurfaceStyle.solid), isTrue);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(glass.AdaptiveGlass), findsNothing);
        expect(
          tester
              .widgetList<glass.GlassContainer>(
                find.byType(glass.GlassContainer),
              )
              .every((card) => card.color!.a == 1),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('content-card no-glass does not turn off a floating blur tool', (
    tester,
  ) async {
    debugIsMobilePlatformOverride = true;
    state.config.settingsGlassMode = 'solid';
    state.config.glassBlur = 16;
    await tester.pumpWidget(
      _host(
        state,
        const Column(
          children: [
            AppCard(style: SurfaceStyle.liquid, child: Text('Opaque card')),
            GlassPanel.floating(
              style: SurfaceStyle.blur,
              child: Text('Floating tool'),
            ),
          ],
        ),
      ),
    );
    expect(find.byType(MobileSmokeGlassSurface), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.text('Opaque card'), findsOneWidget);
    expect(find.text('Floating tool'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'interactive cards retain tap, keyboard focus and a 44pt target',
    (tester) async {
      debugIsMobilePlatformOverride = true;
      var taps = 0;
      await tester.pumpWidget(
        _host(
          state,
          AppCard(
            style: SurfaceStyle.liquid,
            onTap: () => taps++,
            child: const Text('Open item'),
          ),
        ),
      );
      final ink = find.descendant(
        of: find.byType(AppCard),
        matching: find.byType(InkWell),
      );
      expect(tester.getSize(ink).height, greaterThanOrEqualTo(44));
      await tester.tap(find.text('Open item'));
      await tester.pump();
      expect(taps, 1);
      final sizeBeforeFocus = tester.getSize(find.byType(AppCard));
      final inkElement = tester.element(ink);
      final focus = Focus.of(tester.element(find.text('Open item')));
      focus.requestFocus();
      await tester.pump();
      expect(tester.element(ink), same(inkElement));
      expect(FocusManager.instance.primaryFocus, same(focus));
      expect(focus.hasPrimaryFocus, isTrue);
      expect(tester.getSize(find.byType(AppCard)), sizeBeforeFocus);
      final focusBorder = tester
          .widgetList<Container>(find.byType(Container))
          .map((container) => container.foregroundDecoration)
          .whereType<BoxDecoration>()
          .where((decoration) => decoration.border != null);
      expect(focusBorder, isNotEmpty);
      expect((focusBorder.first.border! as Border).top.width, 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(taps, 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(taps, 3);
      expect(FocusManager.instance.primaryFocus, same(focus));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('solid content grows with large text in a compact viewport', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _host(
        state,
        const SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: AppCard(
              style: SurfaceStyle.liquid,
              padding: EdgeInsets.all(16),
              child: Text(
                'A readable media task stays visible when larger text is enabled.',
              ),
            ),
          ),
        ),
        textScale: 2.6,
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(AppCard)).height, greaterThan(44));
  });
}
