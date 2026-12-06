import 'dart:ui' show PointerDeviceKind, Tristate;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/theme/mobile_ui.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_lens_navbar.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_mobile_nav.dart';
import 'package:ffmpegpp_gui/widgets/mobile_bottom_nav.dart';
import 'package:ffmpegpp_gui/widgets/selection_highlight.dart';
import 'package:ffmpegpp_gui/widgets/sidebar.dart';
import 'package:ffmpegpp_gui/widgets/tabler_icon.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_tab_bar/liquid_glass_tab_bar.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

AppState _state(
  String indicator, {
  String shell = 'gray',
  bool liquidOptIn = false,
}) {
  final state = AppState();
  state.config
    ..language = 'en'
    ..navStyle = shell
    ..mobileNavLiquidGlassEnabled = liquidOptIn
    ..selectionIndicatorStyle = indicator;
  addTearDown(state.dispose);
  return state;
}

Future<void> _mount(
  WidgetTester tester,
  AppState state,
  Widget child, {
  bool reducedMotion = true,
  bool highContrast = false,
  double textScale = 1,
  EdgeInsets padding = EdgeInsets.zero,
}) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reducedMotion,
            highContrast: highContrast,
            textScaler: TextScaler.linear(textScale),
            padding: padding,
          ),
          child: AppGlassTheme(child: child!),
        ),
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

bool _hasLocalBoundary(WidgetTester tester, Finder mask, Type owner) {
  var found = false;
  tester.element(mask).visitAncestorElements((element) {
    if (element.widget.runtimeType == owner) return false;
    found |= element.widget is RepaintBoundary;
    return true;
  });
  return found;
}

void _expectMaterial(WidgetTester tester, Finder mask, String style) {
  if (style == 'liquid' || style == 'blur') {
    expect(
      find.descendant(of: mask, matching: find.byType(BackdropFilter)),
      findsWidgets,
    );
  } else {
    final surface =
        tester
                .widget<DecoratedBox>(
                  find
                      .descendant(of: mask, matching: find.byType(DecoratedBox))
                      .first,
                )
                .decoration
            as BoxDecoration;
    expect(surface.color, style == 'theme' ? isNotNull : isNull);
    expect(surface.border, style == 'outline' ? isNotNull : isNull);
  }
}

const _items = [
  LiquidGlassTabItem(
    icon: TablerIcon(TablerGlyph.movie),
    label: 'Projects',
    semanticLabel: 'Projects tab',
  ),
  LiquidGlassTabItem(
    icon: TablerIcon(TablerGlyph.listDetails),
    label: 'Queue',
    semanticLabel: 'Queue tab',
  ),
  LiquidGlassTabItem(
    icon: TablerIcon(TablerGlyph.settings),
    label: 'Actions',
    semanticLabel: 'Actions tab',
  ),
];

void main() {
  group('LiquidGlassLensNavBar policy', () {
    test('selection material requires opt-in and a liquid nav surface', () {
      expect(
        LiquidGlassLensNavBar.selectionStyleOf(
          optIn: false,
          navStyle: 'liquid',
          indicatorStyle: 'liquid',
        ),
        'theme',
      );
      expect(
        LiquidGlassLensNavBar.selectionStyleOf(
          optIn: true,
          navStyle: 'gray',
          indicatorStyle: 'liquid',
        ),
        'theme',
      );
      expect(
        LiquidGlassLensNavBar.selectionStyleOf(
          optIn: true,
          navStyle: 'liquid',
          indicatorStyle: 'liquid',
        ),
        'liquid',
      );
    });

    testWidgets('interactive lens requires explicit opt-in', (tester) async {
      final state = _state('liquid', shell: 'liquid');
      var enabled = true;
      await _mount(
        tester,
        state,
        Builder(
          builder: (context) {
            enabled = LiquidGlassLensNavBar.enabledOf(
              context,
              optIn: false,
              navStyle: 'liquid',
              indicatorStyle: 'liquid',
            );
            return const SizedBox();
          },
        ),
        reducedMotion: false,
      );
      expect(enabled, isFalse);
    });

    testWidgets('interactive lens requires liquid nav and indicator styles', (
      tester,
    ) async {
      final state = _state('liquid', shell: 'liquid', liquidOptIn: true);
      var enabled = true;
      await _mount(
        tester,
        state,
        Builder(
          builder: (context) {
            enabled = LiquidGlassLensNavBar.enabledOf(
              context,
              optIn: true,
              navStyle: 'gray',
              indicatorStyle: 'liquid',
            );
            return const SizedBox();
          },
        ),
        reducedMotion: false,
      );
      expect(enabled, isFalse);
    });

    testWidgets('interactive lens stays available for regular liquid mode', (
      tester,
    ) async {
      final state = _state('liquid', shell: 'liquid', liquidOptIn: true);
      var enabled = false;
      await _mount(
        tester,
        state,
        Builder(
          builder: (context) {
            enabled = LiquidGlassLensNavBar.enabledOf(
              context,
              optIn: true,
              navStyle: 'liquid',
              indicatorStyle: 'liquid',
            );
            return const SizedBox();
          },
        ),
        reducedMotion: false,
      );
      expect(enabled, isTrue);
    });

    testWidgets('reduced motion disables the interactive lens', (tester) async {
      final state = _state('liquid', shell: 'liquid', liquidOptIn: true);
      var enabled = true;
      await _mount(
        tester,
        state,
        Builder(
          builder: (context) {
            enabled = LiquidGlassLensNavBar.enabledOf(
              context,
              optIn: true,
              navStyle: 'liquid',
              indicatorStyle: 'liquid',
            );
            return const SizedBox();
          },
        ),
        reducedMotion: true,
      );
      expect(enabled, isFalse);
    });

    testWidgets('high contrast disables the interactive lens', (tester) async {
      final state = _state('liquid', shell: 'liquid', liquidOptIn: true);
      var enabled = true;
      await _mount(
        tester,
        state,
        Builder(
          builder: (context) {
            enabled = LiquidGlassLensNavBar.enabledOf(
              context,
              optIn: true,
              navStyle: 'liquid',
              indicatorStyle: 'liquid',
            );
            return const SizedBox();
          },
        ),
        reducedMotion: false,
        highContrast: true,
      );
      expect(enabled, isFalse);
    });
  });

  testWidgets(
    'desktop sidebar suppresses pressed ink but still selects pages',
    (tester) async {
      final state = _state('theme');
      var selected = 0;
      final selections = <int>[];
      await _mount(
        tester,
        state,
        StatefulBuilder(
          builder: (context, setState) => Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 190,
              height: 700,
              child: Sidebar(
                selectedIndex: selected,
                onSelected: (index) {
                  selections.add(index);
                  setState(() => selected = index);
                },
              ),
            ),
          ),
        ),
      );

      final item = find.byKey(const ValueKey('sidebar_nav_1'));
      final ink = tester.widget<InkWell>(
        find.descendant(of: item, matching: find.byType(InkWell)).first,
      );
      expect(ink.splashFactory, NoSplash.splashFactory);
      expect(ink.splashColor, Colors.transparent);
      expect(ink.highlightColor, Colors.transparent);
      expect(ink.hoverColor, isNull, reason: 'retain inherited hover feedback');
      expect(ink.overlayColor!.resolve({WidgetState.hovered}), isNull);
      expect(Theme.of(tester.element(item)).hoverColor.a, greaterThan(0));
      expect(
        ink.overlayColor!.resolve({WidgetState.pressed}),
        Colors.transparent,
      );
      expect(
        ink.focusColor,
        isNull,
        reason: 'keep inherited keyboard focus feedback',
      );

      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(selections, [1]);
      expect(
        tester.getSemantics(item).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'sidebar keeps one selection and keyboard access when collapsed',
    (tester) async {
      final state = _state('outline');
      var selected = 0;
      await _mount(
        tester,
        state,
        StatefulBuilder(
          builder: (context, setState) => Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              height: 700,
              child: Sidebar(
                selectedIndex: selected,
                onSelected: (index) => setState(() => selected = index),
              ),
            ),
          ),
        ),
      );
      final selection = find.byKey(const ValueKey('sidebar_selection'));
      expect(selection, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(Sidebar)).width, 72);

      // Traversal moves from the collapse header to Projects, then Queue.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      final queue = find.byKey(const ValueKey('sidebar_nav_1'));
      expect(selected, 1);
      expect(
        tester.getSemantics(queue).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      expect(selection, findsOneWidget);
      expect(tester.getTopLeft(selection).dy, tester.getTopLeft(queue).dy);
      expect(tester.getSize(selection).height, 40);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('sidebar_nav_2'))),
      );
      await tester.pumpAndSettle();
      expect(
        selected,
        1,
        reason: 'hover must not move the selected destination',
      );
      expect(selection, findsOneWidget);
      await mouse.removePointer();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('scaled mobile list keeps its last row above the nav', (
    tester,
  ) async {
    final previousMobile = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
    addTearDown(() => debugIsMobilePlatformOverride = previousMobile);
    final state = _state('liquid', shell: 'gray');
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    late double clearance;
    late double barClearance;
    await _mount(
      tester,
      state,
      Builder(
        builder: (context) {
          clearance = MobileUi.mainListPadding(context: context).bottom;
          barClearance = AppLiquidTabBar.clearanceOf(context);
          return Stack(
            children: [
              ListView(
                controller: scroll,
                padding: MobileUi.mainListPadding(context: context),
                children: [
                  for (var i = 0; i < 20; i++)
                    SizedBox(
                      key: ValueKey('clearance-row-$i'),
                      height: 80,
                      child: Text('Row $i'),
                    ),
                ],
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LiquidGlassMobileNav(
                  selectedIndex: 0,
                  onSelected: (_) {},
                ),
              ),
            ],
          );
        },
      ),
      textScale: 2,
      padding: const EdgeInsets.only(bottom: 34),
    );
    // At 2x text the default labels get two lines instead of being compressed.
    final expectedCapsuleHeight =
        kAppLiquidTabBarStyle.iconSize + 6 + 11 * 2 * 1.2 * 2 + 8;
    expect(
      clearance,
      closeTo(
        34 +
            MobileUi.navBottomGap +
            expectedCapsuleHeight +
            kAppLiquidTabBarStyle.capsuleInset * 2 +
            6,
        0.01,
      ),
    );
    expect(clearance, closeTo(barClearance, 0.01));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    final lastRow = tester.getRect(
      find.byKey(const ValueKey('clearance-row-19')),
    );
    final nav = tester.getRect(find.byType(LiquidGlassMobileNav));
    expect(nav.height, closeTo(clearance, 0.01));
    expect(lastRow.bottom, lessThanOrEqualTo(nav.top + 0.01));
    expect(tester.takeException(), isNull);
  });

  group('MobileNavRail selection highlight', () {
    for (final style in ['theme', 'liquid', 'blur', 'outline']) {
      testWidgets(
        'should use $style while preserving rail selection and dragging',
        (tester) async {
          final state = _state(style, shell: 'liquid', liquidOptIn: true);
          final selections = <int>[];
          var selected = 0;
          await _mount(
            tester,
            state,
            Align(
              alignment: Alignment.centerLeft,
              child: StatefulBuilder(
                builder: (context, setState) => MobileNavRail(
                  placement: MobileNavPlacement.left,
                  selectedIndex: selected,
                  onSelected: (index) {
                    setState(() => selected = index);
                    selections.add(index);
                  },
                ),
              ),
            ),
          );
          final mask = find.byType(SelectionHighlight);
          expect(mask, findsOneWidget);
          _expectMaterial(tester, mask, style);
          expect(_hasLocalBoundary(tester, mask, MobileNavRail), isFalse);
          final first = find.byKey(const ValueKey('mobile-rail-item-0'));
          final last = find.byKey(const ValueKey('mobile-rail-item-3'));
          await tester.dragFrom(
            tester.getCenter(first),
            tester.getCenter(last) - tester.getCenter(first),
          );
          await tester.pumpAndSettle();
          expect(selections.last, 3);
          expect(
            tester.getSemantics(last).flagsCollection.isSelected,
            Tristate.isTrue,
          );
          final positioned = find.descendant(
            of: find.byType(MobileNavRail),
            matching: find.byType(AnimatedPositioned),
          );
          expect(
            tester.widget<AnimatedPositioned>(positioned).duration,
            Duration.zero,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('should keep the mask following PageController movement', (
      tester,
    ) async {
      final state = _state('blur');
      final controller = PageController();
      addTearDown(controller.dispose);
      await _mount(
        tester,
        state,
        Stack(
          children: [
            PageView(
              controller: controller,
              children: const [SizedBox(), SizedBox(), SizedBox(), SizedBox()],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: MobileNavRail(
                placement: MobileNavPlacement.left,
                selectedIndex: 0,
                pageController: controller,
                onSelected: (_) {},
              ),
            ),
          ],
        ),
      );
      final mask = find.byType(SelectionHighlight);
      final initialTop = tester.getTopLeft(mask).dy;
      final movement = controller.animateToPage(
        2,
        duration: const Duration(milliseconds: 400),
        curve: Curves.linear,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.getTopLeft(mask).dy, greaterThan(initialTop + 20));
      await tester.pumpAndSettle();
      await movement;
      expect(tester.takeException(), isNull);
    });
  });

  group('LiquidGlassMobileNav flat selection', () {
    for (final style in ['theme', 'liquid', 'blur', 'outline']) {
      testWidgets(
        'should use $style without changing main navigation indices',
        (tester) async {
          final state = _state(style);
          var selected = 0;
          final selections = <int>[];
          await _mount(
            tester,
            state,
            Align(
              alignment: Alignment.bottomCenter,
              child: StatefulBuilder(
                builder: (context, setState) => LiquidGlassMobileNav(
                  selectedIndex: selected,
                  onSelected: (index) {
                    setState(() => selected = index);
                    selections.add(index);
                  },
                ),
              ),
            ),
          );
          final mask = find.byKey(const ValueKey('flat-nav-selection'));
          _expectMaterial(tester, mask, style);
          await tester.tap(find.byKey(const ValueKey('flat-nav-item-2')));
          await tester.pumpAndSettle();
          expect(selections, [2]);
          expect(
            tester
                .getSemantics(find.byKey(const ValueKey('flat-nav-item-2')))
                .flagsCollection
                .isSelected,
            Tristate.isTrue,
          );
          expect(
            tester
                .getSize(find.byKey(const ValueKey('flat-nav-item-2')))
                .height,
            52,
          );
          expect(
            _hasLocalBoundary(tester, mask, LiquidGlassMobileNav),
            isFalse,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('AppLiquidTabBar configurable indicator', () {
    for (final style in ['theme', 'blur', 'outline']) {
      testWidgets(
        'should preserve callbacks interception and gestures in $style',
        (tester) async {
          final state = _state(style, shell: 'blur');
          final selections = <int>[];
          final intercepted = <int>[];
          var selected = 0;
          await _mount(
            tester,
            state,
            Align(
              alignment: Alignment.bottomCenter,
              child: StatefulBuilder(
                builder: (context, setState) => AppLiquidTabBar(
                  currentIndex: selected,
                  onTap: (index) {
                    setState(() => selected = index);
                    selections.add(index);
                  },
                  onTapIntercept: (index) {
                    if (index != 2) return false;
                    intercepted.add(index);
                    return true;
                  },
                  items: _items,
                ),
              ),
            ),
          );
          final mask = find.byKey(const ValueKey('app-tab-selection'));
          expect(mask, findsOneWidget);
          expect(find.byType(NavGlassShell), findsOneWidget);
          expect(find.byType(LiquidGlassTabBar), findsNothing);
          expect(find.text('Projects'), findsNWidgets(2));
          final first = find.byKey(const ValueKey('app-tab-0'));
          final second = find.byKey(const ValueKey('app-tab-1'));
          final action = find.byKey(const ValueKey('app-tab-2'));
          final initial = tester.getRect(mask);
          await tester.tap(action);
          await tester.pumpAndSettle();
          expect(intercepted, [2]);
          expect(selections, isEmpty);
          expect(tester.getRect(mask), initial);
          await tester.dragFrom(
            tester.getCenter(first),
            tester.getCenter(second) - tester.getCenter(first),
          );
          await tester.pumpAndSettle();
          expect(selections, [1]);
          expect(
            tester.getSemantics(second).flagsCollection.isSelected,
            Tristate.isTrue,
          );
          final hold = await tester.startGesture(tester.getCenter(second));
          await tester.pump(const Duration(milliseconds: 600));
          await hold.moveTo(tester.getCenter(first));
          await hold.up();
          await tester.pumpAndSettle();
          expect(selections.last, 0);
          expect(_hasLocalBoundary(tester, mask, AppLiquidTabBar), isFalse);
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final indicatorStyle in ['theme', 'liquid', 'blur', 'outline']) {
      testWidgets(
        'keeps custom geometry and explicit icon colors in $indicatorStyle',
        (tester) async {
          final state = _state(indicatorStyle, shell: 'liquid');
          const style = LiquidGlassTabBarStyle(
            capsuleHeight: 48,
            capsuleInset: 5,
            capsuleOverhang: 7,
            horizontalMargin: 18,
            bottomGap: 11,
            iconSize: 20,
          );
          await _mount(
            tester,
            state,
            Align(
              alignment: Alignment.bottomCenter,
              child: AppLiquidTabBar(
                currentIndex: 0,
                onTap: (_) {},
                style: style,
                selectedColor: Colors.amber,
                unselectedColor: Colors.cyan,
                items: _items,
              ),
            ),
            padding: const EdgeInsets.only(bottom: 20),
            textScale: 2,
          );
          // Two-line labels at 2x retain their size; the 48px minimum grows.
          final expectedCapsuleHeight =
              style.iconSize + 6 + 11 * 2 * 1.2 * 2 + 8;
          final expectedBarHeight =
              expectedCapsuleHeight + style.capsuleInset * 2;
          final expectedHostHeight =
              expectedBarHeight + 6 + 20 + style.bottomGap!;
          final context = tester.element(find.byType(AppLiquidTabBar));
          expect(
            AppLiquidTabBar.resolveStyle(context, style).capsuleHeight,
            closeTo(expectedCapsuleHeight, 0.01),
          );
          expect(
            tester.getSize(find.byType(AppLiquidTabBar)).height,
            closeTo(expectedHostHeight, 0.01),
          );
          expect(
            AppLiquidTabBar.clearanceOf(context, style),
            closeTo(expectedHostHeight, 0.01),
          );
          expect(find.byType(LiquidGlassTabBar), findsNothing);
          final mask = find.byKey(const ValueKey('app-tab-selection'));
          if (indicatorStyle == 'theme' || indicatorStyle == 'liquid') {
            final library = find.byType(glass.GlassTabBar);
            expect(library, findsOneWidget);
            expect(mask, findsNothing);
            expect(find.byType(NavGlassShell), findsNothing);
            final bar = tester.widget<glass.GlassTabBar>(library);
            expect(bar.barHeight, closeTo(expectedBarHeight, 0.01));
            expect(bar.tabPadding, EdgeInsets.all(style.capsuleInset));
            expect(bar.indicatorExpansion, EdgeInsets.zero);
            expect(bar.indicatorBorderRadius, expectedCapsuleHeight / 2);
            expect(bar.iconSize, style.iconSize);
            expect(bar.selectedIconColor, Colors.amber);
            expect(bar.unselectedIconColor, Colors.cyan);
            expect(bar.selectedLabelColor, Colors.amber);
            expect(bar.unselectedLabelColor, Colors.cyan);
            final barRect = tester.getRect(library);
            expect(barRect.left, style.horizontalMargin);
            expect(barRect.width, 400 - style.horizontalMargin * 2);
            expect(barRect.height, closeTo(expectedBarHeight, 0.01));
            expect(barRect.bottom, 800 - 20 - style.bottomGap!);
            expect(
              tester.widget<Text>(find.text('Projects').first).maxLines,
              2,
            );
          } else {
            expect(find.byType(glass.GlassTabBar), findsNothing);
            expect(
              tester.getSize(mask).height,
              closeTo(expectedCapsuleHeight, 0.01),
            );
            expect(
              tester.getSize(mask).width,
              closeTo(
                (400 -
                            style.horizontalMargin * 2 -
                            (style.capsuleInset + style.capsuleOverhang) * 2) /
                        _items.length +
                    style.capsuleOverhang * 2,
                0.01,
              ),
            );
          }
          final icons = find.descendant(
            of: find.byType(AppLiquidTabBar),
            matching: find.byType(TablerIcon),
          );
          expect(
            tester
                .elementList(icons)
                .map((element) => IconTheme.of(element).color),
            containsAll([Colors.cyan, Colors.amber]),
          );
          if (indicatorStyle == 'blur' || indicatorStyle == 'outline') {
            expect(
              IconTheme.of(tester.element(icons.first)).color,
              Colors.cyan,
            );
            expect(
              IconTheme.of(tester.element(icons.last)).color,
              Colors.amber,
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'should keep semantic and keyboard activation in high contrast',
      (tester) async {
        final state = _state('liquid');
        final selections = <int>[];
        var selected = 0;
        await _mount(
          tester,
          state,
          Align(
            alignment: Alignment.bottomCenter,
            child: StatefulBuilder(
              builder: (context, setState) => AppLiquidTabBar(
                currentIndex: selected,
                onTap: (index) {
                  setState(() => selected = index);
                  selections.add(index);
                },
                items: _items,
              ),
            ),
          ),
          highContrast: true,
        );
        expect(find.byType(LiquidGlassTabBar), findsNothing);
        tester.semantics.tap(find.semantics.byLabel('Queue tab'));
        await tester.pumpAndSettle();
        expect(selections, [1]);
        final mask = find.byKey(const ValueKey('app-tab-selection'));
        final surface =
            tester
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: mask,
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration;
        expect((surface.border! as Border).top.width, 2);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(selections, [1, 0]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('uses one library bar for regular liquid navigation', (
      tester,
    ) async {
      final state = _state('liquid', shell: 'liquid', liquidOptIn: true);
      await _mount(
        tester,
        state,
        Align(
          alignment: Alignment.bottomCenter,
          child: AppLiquidTabBar(currentIndex: 0, onTap: (_) {}, items: _items),
        ),
        reducedMotion: false,
      );
      expect(find.byType(glass.GlassTabBar), findsOneWidget);
      expect(find.byType(LiquidGlassTabBar), findsNothing);
      expect(find.byType(NavGlassShell), findsNothing);
      expect(find.byKey(const ValueKey('app-tab-selection')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('library bar stays mounted when legacy liquid opt-in changes', (
      tester,
    ) async {
      final state = _state('liquid', shell: 'liquid');
      await _mount(
        tester,
        state,
        Align(
          alignment: Alignment.bottomCenter,
          child: AppLiquidTabBar(currentIndex: 0, onTap: (_) {}, items: _items),
        ),
        reducedMotion: false,
      );
      final library = find.byType(glass.GlassTabBar);
      expect(library, findsOneWidget);
      final originalElement = tester.element(library);
      final originalState = tester.state(library);
      expect(find.byType(LiquidGlassTabBar), findsNothing);
      expect(find.byType(NavGlassShell), findsNothing);
      expect(find.byKey(const ValueKey('app-tab-selection')), findsNothing);
      await state.updateConfig(
        (config) => config..mobileNavLiquidGlassEnabled = true,
      );
      await tester.pumpAndSettle();
      expect(library, findsOneWidget);
      expect(tester.element(library), same(originalElement));
      expect(tester.state(library), same(originalState));
      expect(find.byType(LiquidGlassTabBar), findsNothing);
      expect(find.byType(NavGlassShell), findsNothing);
      expect(find.byKey(const ValueKey('app-tab-selection')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'should react to indicator changes without rebuilding for logs',
      (tester) async {
        final state = _state('theme');
        var builds = 0;
        var selected = 0;
        var label = 'Projects';
        late StateSetter setHostState;
        List<LiquidGlassTabItem> items() => [
          LiquidGlassTabItem.builder(
            label: label,
            iconBuilder: (color) {
              builds++;
              return Icon(Icons.movie_outlined, color: color);
            },
          ),
          _items[1],
        ];
        await _mount(
          tester,
          state,
          StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return Align(
                alignment: Alignment.bottomCenter,
                child: AppLiquidTabBar(
                  currentIndex: selected,
                  onTap: (index) => setState(() => selected = index),
                  items: items(),
                ),
              );
            },
          ),
        );
        final before = builds;
        final dragSurface = find
            .byKey(const ValueKey('app-tab-drag-surface'))
            .hitTestable();
        expect(dragSurface, findsOneWidget);
        final navRect = tester.getRect(dragSurface);
        final firstCenter = Offset(
          navRect.left + navRect.width / 4,
          navRect.center.dy,
        );
        final gesture = await tester.startGesture(firstCenter);
        final delta = Offset(navRect.width / 2 / 32, 0);
        for (var frame = 0; frame < 32; frame++) {
          await gesture.moveBy(delta);
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(builds, before, reason: 'drag frames only move the indicator');
        await gesture.up();
        await tester.pumpAndSettle();
        expect(selected, 1);
        expect(
          builds,
          greaterThan(before),
          reason: 'committed selection rebuilds item colors',
        );
        setHostState(() => label = 'Workspaces');
        await tester.pumpAndSettle();
        expect(find.text('Workspaces'), findsNWidgets(2));
        expect(
          builds,
          greaterThan(before),
          reason: 'updated labels rebuild the static tab row',
        );
        final afterLabelUpdate = builds;
        state.addLog('Background progress');
        await tester.pump(const Duration(milliseconds: 200));
        expect(builds, afterLabelUpdate);
        await state.updateConfig(
          (config) => config..selectionIndicatorStyle = 'outline',
        );
        await tester.pumpAndSettle();
        final mask = find.byKey(const ValueKey('app-tab-selection'));
        expect(tester.widget<SelectionHighlight>(mask).style, 'outline');
        _expectMaterial(tester, mask, 'outline');
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
