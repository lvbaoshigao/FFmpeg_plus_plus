import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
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
          child: child!,
        ),
        home: Scaffold(
          body: Align(alignment: Alignment.topCenter, child: child),
        ),
      ),
    );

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
      final originalPills = pills.evaluate().toList();
      final originalFilters = filters.evaluate().toList();
      final titleState = tester.state(find.byType(_Title));
      final layoutState = tester.state(find.byType(MobilePillBarLayout));
      expect(originalPills.length, 2);
      final glass = style == 'liquid' || style == 'blur';
      expect(originalFilters.length, glass ? 2 : 0);

      void expectSameSurfaces() {
        expect(pills.evaluate().toList(), orderedEquals(originalPills));
        expect(filters.evaluate().toList(), orderedEquals(originalFilters));
        expect(tester.state(find.byType(_Title)), same(titleState));
        expect(
          tester.state(find.byType(MobilePillBarLayout)),
          same(layoutState),
        );
        for (final filter in filters.evaluate()) {
          // The foreground fades inside the filter. An ancestor opacity layer
          // would make the backdrop sample a separate offscreen scene.
          expect(
            find.ancestor(
              of: find.byElementPredicate(
                (element) => identical(element, filter),
              ),
              matching: find.byType(Opacity),
            ),
            findsNothing,
          );
        }
      }

      await tester.tap(find.byTooltip('Search'));
      await tester.pump();
      expectSameSurfaces();
      await tester.pump(const Duration(milliseconds: 80));
      expectSameSurfaces();
      final fade = tester.widget<MobileGlassFade>(normal).opacity;
      expect(fade, allOf(greaterThan(0), lessThan(1)));
      for (final filter in tester.widgetList<BackdropFilter>(filters)) {
        expect(filter.enabled, isTrue);
        expect(filter.filter, cachedGlassBlur(12 * fade));
      }
      await tester.pumpAndSettle();
      expectSameSurfaces();
      expect(tester.widget<MobileGlassFade>(normal).opacity, 0);
      for (final filter in tester.widgetList<BackdropFilter>(filters)) {
        expect(filter.enabled, isFalse);
      }
      if (glass) {
        final searchFilters = find.descendant(
          of: find.byKey(const ValueKey('mobile_search_surface')),
          matching: find.byType(BackdropFilter),
        );
        expect(searchFilters, findsOneWidget);
        expect(
          tester.widget<BackdropFilter>(searchFilters).enabled,
          isTrue,
          reason: 'Only the hidden neighboring pills should stop blurring',
        );
      }

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expectSameSurfaces();
      expect(
        tester.widget<MobileGlassFade>(normal).opacity,
        allOf(greaterThan(0), lessThan(1)),
      );
      await tester.pumpAndSettle();
      expectSameSurfaces();
      expect(tester.widget<MobileGlassFade>(normal).opacity, 1);
      expect(find.byType(TextField), findsNothing);
      for (final filter in tester.widgetList<BackdropFilter>(filters)) {
        expect(filter.enabled, isTrue);
        expect(filter.filter, cachedGlassBlur(12));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('initialized desktop glass hides every pixel without remounting', (
    tester,
  ) async {
    debugIsMobilePlatformOverride = false;
    resetDesktopGlassForTesting();
    addTearDown(resetDesktopGlassForTesting);
    final shaderReady = await tester.runAsync(initializeDesktopGlass) ?? false;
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
      reason:
          'The native shader has a fixed rim alpha floor even with zero lighting',
    );
    expect(visibility.maintainState, isTrue);
    expect(visibility.maintainSize, isTrue);
    expect(tester.state(standard), same(glassState));
    expect(tester.state(find.byType(_Title)), same(titleState));
    expect(tester.getSize(standard), originalSize);
    final boundary =
        capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1));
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
  });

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
