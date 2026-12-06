import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:ffmpegpp_gui/widgets/mobile_top_bar.dart';
import 'package:ffmpegpp_gui/widgets/mobile_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _Title extends StatefulWidget {
  const _Title();

  @override
  State<_Title> createState() => _TitleState();
}

class _TitleState extends State<_Title> {
  @override
  Widget build(BuildContext context) => const Text('Library');
}

Widget _host(AppState state, Widget child, {bool reduced = false}) =>
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: AppGlassTheme(child: child!),
        ),
        home: Scaffold(
          body: Align(alignment: Alignment.topCenter, child: child),
        ),
      ),
    );

Future<({ByteData bytes, int width, int height})> _capturePixels(
  WidgetTester tester,
  GlobalKey capture,
) async {
  final boundary =
      capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      return (
        bytes: (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!,
        width: image.width,
        height: image.height,
      );
    } finally {
      image.dispose();
    }
  }))!;
}

Color _pixel(ByteData bytes, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return Color.fromARGB(
    bytes.getUint8(offset + 3),
    bytes.getUint8(offset),
    bytes.getUint8(offset + 1),
    bytes.getUint8(offset + 2),
  );
}

void _expectOnlyBackground(ByteData pixels, Color background) {
  final argb = background.toARGB32();
  var changedPixels = 0;
  for (var offset = 0; offset < pixels.lengthInBytes; offset += 4) {
    if (pixels.getUint8(offset) != (argb >> 16 & 0xFF) ||
        pixels.getUint8(offset + 1) != (argb >> 8 & 0xFF) ||
        pixels.getUint8(offset + 2) != (argb & 0xFF) ||
        pixels.getUint8(offset + 3) != (argb >> 24 & 0xFF)) {
      changedPixels++;
    }
  }
  expect(
    changedPixels,
    0,
    reason: 'A fully hidden pill must leave no fill, text, rim or shadow',
  );
}

void main() {
  bool? previousMobile;
  late AppState state;

  setUp(() {
    previousMobile = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
    state = AppState();
    state.config
      ..glassBlur = 12
      ..cardOpacity = 0.7
      ..borderEnabled = true;
  });

  tearDown(() {
    debugIsMobilePlatformOverride = previousMobile;
    state.dispose();
  });

  for (final style in ['liquid', 'blur', 'theme', 'gray']) {
    testWidgets('$style search keeps adjacent pills and their live surfaces', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      state.config.pillStyle = style;
      var searching = false;
      await tester.pumpWidget(
        _host(
          state,
          StatefulBuilder(
            builder: (context, setState) => MobilePillTopBar(
              title: const _Title(),
              collapseActions: false,
              searching: searching,
              actions: [
                MobileGlassPillAction(
                  icon: Icons.search,
                  tooltip: 'Search',
                  color: Colors.white,
                  onTap: () => setState(() => searching = true),
                ),
                MobileGlassPillAction(
                  icon: Icons.add,
                  tooltip: 'Add',
                  color: Colors.white,
                  onTap: () {},
                ),
              ],
              searchChild: MobileSearchPill(
                hint: 'Find files',
                onClose: () => setState(() => searching = false),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final normal = find.byKey(const ValueKey('mobile_top_bar_normal_fade'));
      final pills = find.descendant(
        of: normal,
        matching: find.byType(MobileGlassPill),
      );
      final filters = find.descendant(
        of: normal,
        matching: find.byType(BackdropFilter),
      );
      final librarySurfaces = find.descendant(
        of: normal,
        matching: find.byKey(const ValueKey('navigation-pill-glass')),
      );
      final originalPills = pills.evaluate().toList();
      final originalFilters = filters.evaluate().toList();
      final originalLibrarySurfaces = librarySurfaces.evaluate().toList();
      final titleState = tester.state(find.byType(_Title));
      final layoutState = tester.state(find.byType(MobilePillBarLayout));
      expect(originalPills.length, 2);
      expect(
        librarySurfaces,
        style == 'liquid' ? findsNWidgets(2) : findsNothing,
      );
      if (style != 'liquid') {
        expect(originalFilters.length, style == 'blur' ? 2 : 0);
      }

      void expectSamePills() {
        expect(pills.evaluate().toList(), orderedEquals(originalPills));
        expect(tester.state(find.byType(_Title)), same(titleState));
        expect(
          tester.state(find.byType(MobilePillBarLayout)),
          same(layoutState),
        );
        for (final surface in [
          ...filters.evaluate(),
          ...librarySurfaces.evaluate(),
        ]) {
          // Keep the optical surface in the parent scene; only its foreground
          // may use an opacity layer, including during a partial search fade.
          expect(
            find.ancestor(
              of: find.byElementPredicate(
                (element) => identical(element, surface),
              ),
              matching: find.byType(Opacity),
            ),
            findsNothing,
          );
        }
      }

      void expectSampling(double fade) {
        if (style == 'blur') {
          expect(filters, findsNWidgets(2));
          for (final filter in tester.widgetList<BackdropFilter>(filters)) {
            expect(filter.enabled, isTrue);
            expect(filter.filter, cachedGlassBlur(12 * fade));
          }
        } else if (style == 'liquid') {
          expect(librarySurfaces, findsNWidgets(2));
          for (final surface in tester.widgetList<lgw.GlassContainer>(
            librarySurfaces,
          )) {
            expect(surface.useOwnLayer, isTrue);
            expect(surface.quality, lgw.GlassQuality.standard);
            expect(surface.settings!.visibility, closeTo(fade, 0.001));
          }
        } else {
          expect(filters, findsNothing);
          expect(librarySurfaces, findsNothing);
        }
      }

      final searchAction = find
          .byWidgetPredicate(
            (widget) => widget is Tooltip && widget.message == 'Search',
          )
          .hitTestable();
      expect(searchAction, findsOneWidget);
      await tester.tap(searchAction);
      await tester.pump();
      expectSamePills();
      await tester.pump(const Duration(milliseconds: 80));
      expectSamePills();
      expect(filters.evaluate().toList(), orderedEquals(originalFilters));
      expect(
        librarySurfaces.evaluate().toList(),
        orderedEquals(originalLibrarySurfaces),
      );
      final fade = tester.widget<MobileGlassFade>(normal).opacity;
      expect(fade, allOf(greaterThan(0), lessThan(1)));
      expectSampling(fade);
      await tester.pumpAndSettle();
      expectSamePills();
      expect(tester.widget<MobileGlassFade>(normal).opacity, 0);
      expect(filters, findsNothing);
      expect(librarySurfaces, findsNothing);
      expect(
        find.descendant(of: normal, matching: find.byType(lgw.GlassContainer)),
        findsNothing,
        reason: 'Fully hidden neighboring pills must stop all surface sampling',
      );
      final searchSurface = find.byKey(const ValueKey('mobile_search_surface'));
      if (style == 'blur') {
        final searchFilters = find.descendant(
          of: searchSurface,
          matching: find.byType(BackdropFilter),
        );
        expect(searchFilters, findsOneWidget);
        expect(tester.widget<BackdropFilter>(searchFilters).enabled, isTrue);
        expect(
          tester.widget<BackdropFilter>(searchFilters).filter,
          cachedGlassBlur(12),
        );
      } else if (style == 'liquid') {
        final searchGlass = find.descendant(
          of: searchSurface,
          matching: find.byKey(const ValueKey('navigation-pill-glass')),
        );
        expect(searchGlass, findsOneWidget);
        expect(
          tester.widget<lgw.GlassContainer>(searchGlass).settings!.visibility,
          1,
        );
      }

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expectSamePills();
      final closingFade = tester.widget<MobileGlassFade>(normal).opacity;
      expect(closingFade, allOf(greaterThan(0), lessThan(1)));
      expectSampling(closingFade);
      final closingFilters = filters.evaluate().toList();
      final closingLibrarySurfaces = librarySurfaces.evaluate().toList();
      await tester.pumpAndSettle();
      expectSamePills();
      expect(filters.evaluate().toList(), orderedEquals(closingFilters));
      expect(
        librarySurfaces.evaluate().toList(),
        orderedEquals(closingLibrarySurfaces),
      );
      expect(tester.widget<MobileGlassFade>(normal).opacity, 1);
      expect(find.byType(TextField), findsNothing);
      expectSampling(1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final style in ['liquid', 'blur', 'theme', 'gray']) {
    testWidgets(
      '$style pill removes every pixel and follows a live scene during fade',
      (tester) async {
        tester.view.physicalSize = const Size(320, 180);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        state.config.pillStyle = style;
        const warm = Color(0xFFB42C30);
        const cool = Color(0xFF2064C4);
        final background = ValueNotifier(warm);
        addTearDown(background.dispose);
        final capture = GlobalKey();
        var fade = 1.0;
        late StateSetter refresh;
        await tester.pumpWidget(
          _host(
            state,
            StatefulBuilder(
              builder: (context, setState) {
                refresh = setState;
                return RepaintBoundary(
                  key: capture,
                  child: SizedBox(
                    width: 240,
                    height: 80,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: ValueListenableBuilder<Color>(
                            valueListenable: background,
                            builder: (context, color, child) =>
                                ColoredBox(color: color),
                          ),
                        ),
                        Center(
                          child: MobileGlassFade(
                            opacity: fade,
                            child: const MobileGlassPill(
                              padding: EdgeInsets.zero,
                              height: 44,
                              child: SizedBox(
                                width: 176,
                                child: Center(child: _Title()),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        final pillState = tester.state(find.byType(MobileGlassPill));
        final titleState = tester.state(find.byType(_Title));
        refresh(() => fade = 0.5);
        await tester.pump();
        if (style == 'blur') {
          final filter = find.byType(BackdropFilter);
          expect(filter, findsOneWidget);
          expect(
            tester.widget<BackdropFilter>(filter).filter,
            cachedGlassBlur(6),
          );
          expect(
            find.ancestor(of: filter, matching: find.byType(Opacity)),
            findsNothing,
          );
          final before = await _capturePixels(tester, capture);
          background.value = cool;
          await tester.pump();
          final after = await _capturePixels(tester, capture);
          final a = _pixel(before.bytes, before.width, 64, 40);
          final b = _pixel(after.bytes, after.width, 64, 40);
          expect(
            ((a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs()) / 3,
            greaterThan(0.15),
            reason: 'The same half-visible blur must sample a scene repaint outside its foreground opacity',
          );
        } else if (style == 'liquid') {
          final surface = find.byKey(const ValueKey('navigation-pill-glass'));
          expect(surface, findsOneWidget);
          expect(
            tester.widget<lgw.GlassContainer>(surface).settings!.visibility,
            0.5,
          );
          expect(
            find.ancestor(of: surface, matching: find.byType(Opacity)),
            findsNothing,
          );
        }
        refresh(() => fade = 0);
        await tester.pump();
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(lgw.GlassContainer), findsNothing);
        expect(tester.state(find.byType(MobileGlassPill)), same(pillState));
        expect(tester.state(find.byType(_Title)), same(titleState));
        final hidden = await _capturePixels(tester, capture);
        _expectOnlyBackground(hidden.bytes, background.value);
        background.value = background.value == warm ? cool : warm;
        await tester.pump();
        final repainted = await _capturePixels(tester, capture);
        _expectOnlyBackground(repainted.bytes, background.value);
        refresh(() => fade = 1);
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(MobileGlassPill)), same(pillState));
        expect(tester.state(find.byType(_Title)), same(titleState));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'initialized desktop glass hides every pixel without remounting',
    (tester) async {
      debugIsMobilePlatformOverride = false;
      resetDesktopGlassForTesting();
      addTearDown(resetDesktopGlassForTesting);
      final shaderReady =
          await tester.runAsync(initializeDesktopGlass) ?? false;
      if (!shaderReady) {
        // Some test engines lack runtime shaders. Still exercise the standard
        // widget and its paint gate, including the package's own safe fallback.
        resetDesktopGlassForTesting(loader: () async => true);
        expect(await initializeDesktopGlass(), isTrue);
      }
      var fade = 1.0;
      late StateSetter refresh;
      final capture = GlobalKey();
      const background = Color(0xFF234567);
      await tester.pumpWidget(
        _host(
          state,
          StatefulBuilder(
            builder: (context, setState) {
              refresh = setState;
              return RepaintBoundary(
                key: capture,
                child: SizedBox(
                  width: 240,
                  height: 80,
                  child: ColoredBox(
                    color: background,
                    child: Center(
                      child: MobileGlassFade(
                        opacity: fade,
                        child: LiquidGlassBackdrop(
                          borderRadius: BorderRadius.circular(22),
                          tuning: const GlassTuning(blur: 12),
                          shadow: null,
                          child: const SizedBox(
                            width: 160,
                            height: 44,
                            child: _Title(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final standard = find.byType(lgw.LightweightLiquidGlass);
      expect(standard, findsOneWidget);
      final glassState = tester.state(standard);
      final titleState = tester.state(find.byType(_Title));
      final originalSize = tester.getSize(standard);
      refresh(() => fade = 0.5);
      await tester.pump();
      expect(tester.state(standard), same(glassState));
      expect(
        find.ancestor(of: standard, matching: find.byType(Opacity)),
        findsNothing,
      );
      refresh(() => fade = 0);
      await tester.pump();
      final visibility = tester.widget<Visibility>(
        find.ancestor(of: standard, matching: find.byType(Visibility)).first,
      );
      expect(
        visibility.visible,
        isFalse,
        reason: 'The native shader has a fixed rim alpha floor even with zero lighting',
      );
      expect(visibility.maintainState, isTrue);
      expect(visibility.maintainSize, isTrue);
      expect(tester.state(standard), same(glassState));
      expect(tester.state(find.byType(_Title)), same(titleState));
      expect(tester.getSize(standard), originalSize);
      final boundary =
          capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await tester.runAsync(
        () => boundary.toImage(pixelRatio: 1),
      );
      final pixels = await tester.runAsync(
        () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
      );
      expect(pixels, isNotNull);
      var changedPixels = 0;
      for (var i = 0; i < pixels!.lengthInBytes; i += 4) {
        if (pixels.getUint8(i) != 0x23 ||
            pixels.getUint8(i + 1) != 0x45 ||
            pixels.getUint8(i + 2) != 0x67 ||
            pixels.getUint8(i + 3) != 255) {
          changedPixels++;
        }
      }
      image!.dispose();
      expect(
        changedPixels,
        0,
        reason: 'A hidden pill must leave no shader rim or shadow',
      );
      refresh(() => fade = 1);
      await tester.pump();
      expect(tester.state(standard), same(glassState));
      expect(tester.state(find.byType(_Title)), same(titleState));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('search reversals and motion changes preserve pills and focus', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    state.config.pillStyle = 'liquid';
    final previousFocus = FocusNode();
    final searchFocus = FocusNode();
    addTearDown(previousFocus.dispose);
    addTearDown(searchFocus.dispose);
    var searching = false;
    var reduced = false;
    late StateSetter refresh;
    await tester.pumpWidget(
      _host(
        state,
        StatefulBuilder(
          builder: (context, setState) {
            refresh = setState;
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: Focus(
                focusNode: previousFocus,
                child: MobilePillTopBar(
                  title: const _Title(),
                  searching: searching,
                  actions: [
                    MobileGlassPillAction(
                      icon: Icons.search,
                      tooltip: 'Search',
                      color: Colors.white,
                      onTap: () => setState(() => searching = true),
                    ),
                  ],
                  searchChild: MobileSearchPill(
                    focusNode: searchFocus,
                    hint: 'Find files',
                    onClose: () => setState(() => searching = false),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    previousFocus.requestFocus();
    await tester.pump();
    final normal = find.byKey(const ValueKey('mobile_top_bar_normal_fade'));
    final titleState = tester.state(find.byType(_Title));
    final pills = find.descendant(
      of: normal,
      matching: find.byType(MobileGlassPill),
    );
    final originalPills = pills.evaluate().toList();
    final searchSurface = find.byKey(const ValueKey('mobile_search_surface'));
    final originalSearchSurface = tester.element(searchSurface);
    void expectSamePills() {
      expect(pills.evaluate().toList(), orderedEquals(originalPills));
      expect(tester.state(find.byType(_Title)), same(titleState));
      expect(tester.element(searchSurface), same(originalSearchSurface));
      expect(tester.takeException(), isNull);
    }

    refresh(() => searching = true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expectSamePills();
    expect(searchFocus.hasPrimaryFocus, isTrue);
    refresh(() => searching = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expectSamePills();
    expect(find.byType(TextField), findsNothing);
    expect(previousFocus.hasPrimaryFocus, isTrue);
    refresh(() => searching = true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expectSamePills();
    expect(searchFocus.hasPrimaryFocus, isTrue);

    refresh(() => reduced = true);
    await tester.pump();
    await tester.pump();
    expectSamePills();
    expect(tester.widget<MobileGlassFade>(normal).opacity, 0);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(searchFocus.hasPrimaryFocus, isTrue);
    refresh(() => searching = false);
    await tester.pump();
    await tester.pump();
    expectSamePills();
    expect(tester.widget<MobileGlassFade>(normal).opacity, 1);
    expect(previousFocus.hasPrimaryFocus, isTrue);
    expect(find.byType(TextField), findsNothing);
    refresh(() => reduced = false);
    await tester.pumpAndSettle();
    expectSamePills();
    expect(tester.widget<MobileGlassFade>(normal).opacity, 1);
    expect(
      tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)),
      everyElement(
        isA<BackdropFilter>().having(
          (filter) => filter.enabled,
          'enabled',
          true,
        ),
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'reduced motion search hides pills immediately without remounting',
    (tester) async {
      state.config.pillStyle = 'liquid';
      var searching = false;
      late StateSetter refresh;
      await tester.pumpWidget(
        _host(
          state,
          StatefulBuilder(
            builder: (context, setState) {
              refresh = setState;
              return MobilePillTopBar(
                title: const _Title(),
                searching: searching,
                actions: [
                  MobileGlassPillAction(
                    icon: Icons.search,
                    tooltip: 'Search',
                    color: Colors.white,
                    onTap: () => setState(() => searching = true),
                  ),
                ],
                searchChild: MobileSearchPill(
                  hint: 'Find files',
                  onClose: () => setState(() => searching = false),
                ),
              );
            },
          ),
          reduced: true,
        ),
      );
      final titleState = tester.state(find.byType(_Title));
      refresh(() => searching = true);
      await tester.pump();
      await tester.pump();
      final normal = find.byKey(const ValueKey('mobile_top_bar_normal_fade'));
      expect(tester.widget<MobileGlassFade>(normal).opacity, 0);
      expect(tester.state(find.byType(_Title)), same(titleState));
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      refresh(() => searching = false);
      await tester.pump();
      expect(tester.widget<MobileGlassFade>(normal).opacity, 1);
      expect(tester.state(find.byType(_Title)), same(titleState));
      expect(find.byType(TextField), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
