import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:ffmpegpp_gui/widgets/liquid_modality_pills.dart';
import 'package:ffmpegpp_gui/widgets/option_menu_bar.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _State extends AppState {
  void changed() => notifyListeners();
}

Widget _host(Widget child, [_State? state]) {
  final app = MaterialApp(
    builder: (context, child) => AppGlassTheme(child: child!),
    home: Scaffold(body: Center(child: child)),
  );
  return state == null
      ? app
      : ChangeNotifierProvider<AppState>.value(value: state, child: app);
}

Widget _pills() => SizedBox(
  width: 320,
  child: LiquidModalityPills(
    selected: const {'text'},
    onToggle: (_) {},
    onReorder: (_, _) {},
    labelOf: (value) => value,
    iconOf: (_) => Icons.text_fields,
  ),
);

LiquidGlassPainter _painter(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((widget) => widget.painter)
    .whereType<LiquidGlassPainter>()
    .first;

glass.LiquidGlassSettings _menuSettings(WidgetTester tester) {
  final container = find.byType(glass.GlassContainer);
  expect(container, findsOneWidget);
  final widget = tester.widget<glass.GlassContainer>(container);
  expect(widget.useOwnLayer, isTrue);
  expect(widget.settings, isNotNull);
  final renderer = tester.widget<glass.AdaptiveGlass>(
    find
        .descendant(of: container, matching: find.byType(glass.AdaptiveGlass))
        .first,
  );
  expect(renderer.settings, widget.settings);
  return widget.settings!;
}

LinearGradient _menuSheen(WidgetTester tester) => tester
    .widgetList<DecoratedBox>(
      find.descendant(
        of: find.byType(glass.GlassContainer),
        matching: find.byType(DecoratedBox),
      ),
    )
    .map((widget) => widget.decoration)
    .whereType<BoxDecoration>()
    .map((decoration) => decoration.gradient)
    .whereType<LinearGradient>()
    .single;

void main() {
  group('liquidGlassSettingsFor', () {
    test(
      'should retain settings identity across soft and regular surfaces',
      () {
        const tuning = GlassTuning();
        final regular = liquidGlassSettingsFor(tuning);
        final soft = liquidGlassSettingsFor(tuning, soft: true);
        expect(soft.blurRadiusPx, closeTo(4.8, 0.001));
        expect(regular.blurRadiusPx, 0);
        expect(identical(liquidGlassSettingsFor(tuning), regular), isTrue);
        expect(
          identical(liquidGlassSettingsFor(tuning, soft: true), soft),
          isTrue,
        );
      },
    );

    test('should honor zero blur and bound floating surface softening', () {
      expect(
        liquidGlassSettingsFor(
          const GlassTuning(blur: 0),
          soft: true,
        ).blurRadiusPx,
        0,
      );
      expect(
        liquidGlassSettingsFor(
          const GlassTuning(blur: 100),
          soft: true,
        ).blurRadiusPx,
        9,
      );
    });
  });
  test('effective sigma rejects non-finite input', () {
    for (final value in [
      double.nan,
      double.infinity,
      double.negativeInfinity,
      -1.0,
    ]) {
      expect(effectiveGlassSigma(value), 0);
    }
    expect(effectiveGlassSigma(16), 8);
    expect(tunedGlassSigma(6, const GlassTuning()), 6);
  });

  testWidgets('backdrop clamps implicit and explicit sigma at the boundary', (
    tester,
  ) async {
    final state = _State();
    for (final sigma in [null, 30.0, double.nan, double.infinity, -1.0]) {
      await tester.pumpWidget(
        _host(
          LiquidGlassBackdrop(
            borderRadius: BorderRadius.circular(12),
            sigma: sigma,
            child: const SizedBox(width: 120, height: 44),
          ),
          state,
        ),
      );
      final filter = tester
          .widget<BackdropFilter>(find.byType(BackdropFilter))
          .filter;
      expect(
        identical(
          filter,
          cachedGlassBlur(sigma == null || sigma == 30 ? 8 : 0),
        ),
        isTrue,
      );
    }
  });

  testWidgets('public panel uses explicit tuning without a provider', (
    tester,
  ) async {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
    const tuning = GlassTuning(
      blur: 2,
      clarity: 1,
      highlight: 0.3,
      lightPos: 0.6,
      edge: 0,
    );
    Future<void> show(GlassTuning value) => tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => optionMenuPanel(
            context: context,
            scheme: scheme,
            appearance: 'liquid',
            tuning: value,
            child: const SizedBox(width: 120, height: 44),
          ),
        ),
      ),
    );
    await show(const GlassTuning());
    final initial = _menuSettings(tester);
    final initialSheen = _menuSheen(tester);
    expect(initial.blur, 6);
    expect(initial.lightIntensity, 0);
    expect(initial.rimLight, greaterThan(0));
    expect(initial.frostOpacity, greaterThan(0));
    await show(tuning);
    final tuned = _menuSettings(tester);
    expect(tuned.blur, 0.75);
    // iOS 27's filled surface keeps its interior specular light disabled;
    // the visible highlight is the menu's directional sheen below.
    expect(tuned.lightIntensity, initial.lightIntensity);
    expect(
      tuned.lightAngle,
      closeTo(initial.lightAngle + 0.6 * math.pi, 0.00001),
    );
    expect(tuned.rimLight, 0);
    expect(tuned.frostOpacity, 0);
    final sheen = _menuSheen(tester);
    expect(sheen.colors.first.a, closeTo(0.14 * 0.3, 0.00001));
    expect(sheen.begin, isNot(initialSheen.begin));
    expect(find.byType(LiquidGlassBackdrop), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('optionMenuPanel', () {
    const contentKey = ValueKey('menuContent');
    final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
    final content = find.byKey(contentKey);
    final material = find
        .ancestor(of: content, matching: find.byType(Material))
        .first;
    final backdrop = find.ancestor(
      of: content,
      matching: find.byType(BackdropFilter),
    );

    Future<void> showPanel(
      WidgetTester tester,
      String appearance,
      GlassTuning tuning,
    ) => tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => optionMenuPanel(
            context: context,
            scheme: scheme,
            appearance: appearance,
            tuning: tuning,
            child: const SizedBox(key: contentKey, width: 120, height: 44),
          ),
        ),
      ),
    );

    testWidgets('should keep the theme surface opaque when tuning changes', (
      tester,
    ) async {
      await showPanel(tester, 'theme', const GlassTuning(blur: 30, clarity: 1));
      expect(tester.widget<Material>(material).color, scheme.surface);
      expect(backdrop, findsNothing);
    });

    for (final (appearance, baseSigma) in [
      ('frosted', 8.0),
      ('highlight', 4.0),
    ]) {
      testWidgets('should update $appearance tint and blur with tuning', (
        tester,
      ) async {
        // Start above the readability floor so clarity still has a measurable
        // effect; default/high clarity may already share the safe minimum.
        await showPanel(tester, appearance, const GlassTuning(clarity: 0));
        final initialTint = tester.widget<Material>(material).color!;
        expect(
          tester.widget<BackdropFilter>(backdrop).filter,
          same(cachedGlassBlur(baseSigma)),
        );

        await showPanel(
          tester,
          appearance,
          const GlassTuning(blur: 8, clarity: 0.65),
        );
        final tunedTint = tester.widget<Material>(material).color!;
        expect(tunedTint.a, inExclusiveRange(0, initialTint.a));
        expect(
          tunedTint.a,
          greaterThanOrEqualTo(appearance == 'frosted' ? 0.98 : 0.96),
        );
        expect(tunedTint.withValues(alpha: initialTint.a), initialTint);
        expect(
          tester.widget<BackdropFilter>(backdrop).filter,
          same(cachedGlassBlur(baseSigma / 2)),
        );
        expect(find.byType(LiquidGlassBackdrop), findsNothing);
      });
    }
  });

  for (final brightness in Brightness.values) {
    for (final appearance in ['liquid', 'frosted', 'highlight']) {
      testWidgets(
        '$brightness $appearance maximum clarity preserves rendered label contrast',
        (tester) async {
          final previousMobile = debugIsMobilePlatformOverride;
          debugIsMobilePlatformOverride = false;
          addTearDown(() => debugIsMobilePlatformOverride = previousMobile);
          resetDesktopGlassForTesting();
          addTearDown(resetDesktopGlassForTesting);
          final capture = GlobalKey();
          final scheme = ColorScheme.fromSeed(
            seedColor: Colors.blue,
            brightness: brightness,
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(colorScheme: scheme),
              home: Scaffold(
                body: Center(
                  child: RepaintBoundary(
                    key: capture,
                    child: ColoredBox(
                      color: brightness == Brightness.dark
                          ? Colors.white
                          : Colors.black,
                      child: Builder(
                        builder: (context) => optionMenuPanel(
                          context: context,
                          scheme: scheme,
                          appearance: appearance,
                          tuning: const GlassTuning(
                            blur: 0,
                            clarity: 1,
                            highlight: 1.6,
                            lightPos: 1,
                            edge: 2,
                          ),
                          child: const SizedBox(width: 120, height: 44),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          final boundary =
              capture.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final samples = await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 1);
            try {
              final bytes = (await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!;
              return [
                for (final y in [12, 22, 32])
                  for (final x in [18, 60, 102])
                    Color.fromARGB(
                      255,
                      bytes.getUint8((y * image.width + x) * 4),
                      bytes.getUint8((y * image.width + x) * 4 + 1),
                      bytes.getUint8((y * image.width + x) * 4 + 2),
                    ),
              ];
            } finally {
              image.dispose();
            }
          });
          double contrast(Color foreground, Color background) {
            final a = foreground.computeLuminance();
            final b = background.computeLuminance();
            return a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
          }

          for (final pixel in samples!) {
            for (final row in [
              pixel,
              Color.alphaBlend(scheme.onSurface.withAlpha(14), pixel),
            ]) {
              for (final ink in [
                scheme.onSurface,
                scheme.onSurfaceVariant,
                scheme.error,
              ]) {
                expect(
                  contrast(ink, row),
                  greaterThanOrEqualTo(4.5),
                  reason: 'Extreme clarity must preserve normal and selected labels',
                );
              }
              expect(contrast(scheme.primary, row), greaterThanOrEqualTo(3));
            }
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final scale in [false, true]) {
    testWidgets(
      '${scale ? 'ScaleMenuButton' : 'OptionMenuBar'} subscribes to liquid tuning',
      (tester) async {
        final state = _State()..config.dropdownAppearance = 'liquid';
        addTearDown(state.dispose);
        final menu = scale
            ? ScaleMenuButton<String>(
                icon: Icons.more_vert,
                items: const [OptionItem('one', 'One')],
                onSelected: (_) {},
              )
            : SizedBox(
                width: 160,
                child: OptionMenuBar<String>(
                  value: 'one',
                  items: const [OptionItem('one', 'One')],
                  onChanged: (_) {},
                ),
              );
        await tester.pumpWidget(_host(menu, state));
        await tester.tap(
          scale ? find.byIcon(Icons.more_vert) : find.text('One'),
        );
        await tester.pumpAndSettle();
        final initial = _menuSettings(tester);
        final initialSheen = _menuSheen(tester);
        expect(initial.blur, 6);
        expect(initial.lightIntensity, 0);
        expect(initial.rimLight, greaterThan(0));
        expect(initial.frostOpacity, greaterThan(0));
        state.config
          ..glassBlur = 3
          ..glassClarity = 1
          ..glassHighlight = 0.2
          ..glassLightPos = 0.8
          ..glassEdge = 0;
        state.changed();
        await tester.pumpAndSettle();
        final tuned = _menuSettings(tester);
        expect(tuned.blur, 1.125);
        expect(tuned.lightIntensity, initial.lightIntensity);
        expect(
          tuned.lightAngle,
          closeTo(initial.lightAngle + 0.8 * math.pi, 0.00001),
        );
        expect(tuned.rimLight, 0);
        expect(tuned.frostOpacity, 0);
        final sheen = _menuSheen(tester);
        expect(sheen.colors.first.a, closeTo(0.14 * 0.2, 0.00001));
        expect(sheen.begin, isNot(initialSheen.begin));
        expect(sheen.end, isNot(initialSheen.end));
        final materials = tester.widgetList<Material>(
          find.descendant(
            of: find.byType(glass.GlassContainer),
            matching: find.byType(Material),
          ),
        );
        expect(
          materials.first.color!.a,
          allOf(greaterThanOrEqualTo(0.96), lessThan(1)),
          reason: 'Maximum clarity keeps the menu readable and translucent',
        );
        expect(find.byType(LiquidGlassBackdrop), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'modality pills safely switch liquid on and off without changing widths',
    (tester) async {
      final state = _State();
      state.config.glassEffect = 'none';
      await tester.pumpWidget(_host(_pills(), state));
      final width = tester
          .getSize(find.byKey(const ValueKey('modality_text')))
          .width;
      expect(find.byType(LiquidGlassBackdrop), findsNothing);
      state.config
        ..glassEffect = 'liquid'
        ..glassBlur = 2
        ..glassHighlight = 0.4
        ..glassLightPos = 0.7
        ..glassEdge = 0;
      state.changed();
      await tester.pumpAndSettle();
      expect(find.byType(LiquidGlassBackdrop), findsNWidgets(3));
      expect(_painter(tester).highlight, 0.4);
      expect(_painter(tester).lightPos, 0.7);
      expect(_painter(tester).edge, 0);
      expect(
        tester.getSize(find.byKey(const ValueKey('modality_text'))).width,
        width,
      );
      state.config.glassEffect = 'none';
      state.changed();
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      await tester.pumpWidget(_host(_pills()));
      expect(tester.takeException(), isNull);
    },
  );
}
