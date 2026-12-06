import 'dart:ui' show Tristate;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_mobile_nav.dart';
import 'package:ffmpegpp_gui/widgets/mobile_bottom_nav.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:ffmpegpp_gui/widgets/mobile_nav_scope.dart';
import 'package:ffmpegpp_gui/widgets/mobile_top_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_tab_bar/liquid_glass_tab_bar.dart' as legacy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:oc_liquid_glass/oc_liquid_glass.dart';
import 'package:provider/provider.dart';

Widget _host(
  AppState state,
  Widget child, {
  Brightness brightness = Brightness.light,
  EdgeInsets safe = EdgeInsets.zero,
  double textScale = 1,
  bool highContrast = false,
  bool reduceMotion = false,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: ThemeData.from(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF935CB7),
        brightness: brightness,
      ),
    ),
    builder: (context, navigator) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        padding: safe,
        viewPadding: safe,
        textScaler: TextScaler.linear(textScale),
        highContrast: highContrast,
        disableAnimations: reduceMotion,
      ),
      child: glass.GlassTheme(
        data: glass.GlassThemeData.ios27(brightness: brightness),
        child: glass.GlassAccessibilityScope(child: navigator!),
      ),
    ),
    home: Scaffold(
      body: Align(alignment: Alignment.bottomCenter, child: child),
    ),
  ),
);

void main() {
  late AppState state;
  bool? previousMobile;

  setUp(() {
    previousMobile = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
    state = AppState();
    state.config
      ..language = 'en'
      ..navStyle = 'liquid'
      ..pillStyle = 'liquid'
      ..selectionIndicatorStyle = 'theme'
      ..mobileNavHideLabels = false
      ..mobileNavLiquidGlassEnabled = false
      ..glassFollowTheme = false;
  });

  tearDown(() {
    state.dispose();
    debugIsMobilePlatformOverride = previousMobile;
  });

  for (final brightness in Brightness.values) {
    testWidgets('default $brightness navigation uses one library bar', (
      tester,
    ) async {
      var selected = 0;
      final requests = <int>[];
      await tester.pumpWidget(
        _host(
          state,
          StatefulBuilder(
            builder: (context, setState) => LiquidGlassMobileNav(
              selectedIndex: selected,
              onSelected: (index) {
                requests.add(index);
                setState(() => selected = index);
              },
            ),
          ),
          brightness: brightness,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(glass.GlassTabBar), findsOneWidget);
      expect(find.byType(legacy.LiquidGlassTabBar), findsNothing);
      expect(find.byType(OCLiquidGlassGroup), findsNothing);
      expect(find.byType(OCLiquidGlass), findsNothing);
      for (final label in ['Projects', 'Queue', 'Configs', 'Settings']) {
        expect(find.text(label), findsWidgets);
        expect(find.bySemanticsLabel(label), findsOneWidget);
      }
      final bar = tester.widget<glass.GlassTabBar>(
        find.byType(glass.GlassTabBar),
      );
      final scheme = Theme.of(tester.element(find.byType(AppLiquidTabBar)))
          .colorScheme;
      expect(bar.selectedIconColor, scheme.onSurface);
      expect(
        bar.settings!.glassColor.r,
        closeTo(bar.settings!.glassColor.g, 0.02),
      );
      expect(
        bar.settings!.glassColor.g,
        closeTo(bar.settings!.glassColor.b, 0.02),
      );
      await tester.tap(find.bySemanticsLabel('Queue'));
      await tester.pumpAndSettle();
      expect(requests, [1]);
      expect(
        tester
            .getSemantics(find.bySemanticsLabel('Queue'))
            .flagsCollection
            .isSelected,
        Tristate.isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final textScale in [1.0, 2.0]) {
    testWidgets('320px / $textScale text keeps labels, targets and clearance', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      state.config.pluginsEnabled = true;
      const safe = EdgeInsets.only(bottom: 34);
      await tester.pumpWidget(
        _host(
          state,
          LiquidGlassMobileNav(selectedIndex: 0, onSelected: (_) {}),
          safe: safe,
          textScale: textScale,
        ),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(AppLiquidTabBar));
      final barRect = tester.getRect(
        find.byKey(const ValueKey('app-library-glass-tab-bar')),
      );
      expect(barRect.bottom, closeTo(700 - 34 - 8, 0.1));
      expect(
        barRect.left,
        greaterThanOrEqualTo(kAppLiquidTabBarStyle.horizontalMargin),
      );
      expect(
        AppLiquidTabBar.clearanceOf(context),
        closeTo(mobileNavClearanceOf(context), 0.1),
      );
      for (final label in [
        'Projects',
        'Queue',
        'Configs',
        'Settings',
        'Plugins',
      ]) {
        final target = tester.getRect(find.bySemanticsLabel(label));
        expect(target.width, greaterThanOrEqualTo(44));
        expect(target.height, greaterThanOrEqualTo(44));
        final text = tester.widget<Text>(find.text(label).first);
        expect(text.style!.fontSize, greaterThanOrEqualTo(11));
        expect(text.maxLines, textScale > 1.3 ? 2 : 1);
      }
      if (textScale == 2) expect(barRect.height, greaterThan(80));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'secondary API preserves intercept, builder icons and keyboard activation',
    (tester) async {
      var selected = 0;
      final requests = <int>[];
      var actions = 0;
      await tester.pumpWidget(
        _host(
          state,
          StatefulBuilder(
            builder: (context, setState) => AppLiquidTabBar(
              currentIndex: selected,
              onTap: (index) {
                requests.add(index);
                setState(() => selected = index);
              },
              onTapIntercept: (index) {
                if (index != 2) return false;
                actions++;
                return true;
              },
              items: [
                const LiquidGlassTabItem(
                  icon: Icon(Icons.folder),
                  label: 'Files',
                ),
                LiquidGlassTabItem.builder(
                  label: 'Models',
                  iconBuilder: (color) => Icon(Icons.layers, color: color),
                ),
                const LiquidGlassTabItem(
                  icon: Icon(Icons.add),
                  label: 'Action',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Action'));
      await tester.pumpAndSettle();
      expect(actions, 1);
      expect(requests, isEmpty);
      expect(
        tester
            .widget<glass.GlassTabBar>(find.byType(glass.GlassTabBar))
            .selectedIndex,
        0,
      );
      // The library supplies focus traversal and Enter/Space semantics for each tab.
      final modelFocus = tester.widget<FocusableActionDetector>(
        find
            .descendant(
              of: find.bySemanticsLabel('Models'),
              matching: find.byType(FocusableActionDetector),
            )
            .first,
      );
      modelFocus.focusNode!.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(requests, [1]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('library tab drag retains stable destination IDs', (
    tester,
  ) async {
    var selected = 0;
    final requests = <int>[];
    await tester.pumpWidget(
      _host(
        state,
        StatefulBuilder(
          builder: (context, setState) => LiquidGlassMobileNav(
            selectedIndex: selected,
            onSelected: (index) {
              requests.add(index);
              setState(() => selected = index);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      tester.getCenter(find.bySemanticsLabel('Projects')),
    );
    await gesture.moveBy(const Offset(20, 0));
    await gesture.moveTo(tester.getCenter(find.bySemanticsLabel('Settings')));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(requests.last, settingsNavDestination);
    expect(selected, settingsNavDestination);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('landscape navigation stays inside side and home safe areas', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(768, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const safe = EdgeInsets.fromLTRB(44, 0, 24, 21);
    await tester.pumpWidget(
      _host(
        state,
        LiquidGlassMobileNav(selectedIndex: 0, onSelected: (_) {}),
        safe: safe,
      ),
    );
    await tester.pumpAndSettle();
    final rect = tester.getRect(
      find.byKey(const ValueKey('app-library-glass-tab-bar')),
    );
    expect(
      rect.left,
      greaterThanOrEqualTo(safe.left + kAppLiquidTabBarStyle.horizontalMargin),
    );
    expect(
      rect.right,
      lessThanOrEqualTo(
        768 - safe.right - kAppLiquidTabBarStyle.horizontalMargin,
      ),
    );
    expect(rect.bottom, closeTo(390 - safe.bottom - 8, 0.1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'icon-only setting preserves semantic destinations and tooltip names',
    (tester) async {
      state.config
        ..mobileNavHideLabels = true
        ..pluginsEnabled = true;
      final requests = <int>[];
      await tester.pumpWidget(
        _host(
          state,
          LiquidGlassMobileNav(selectedIndex: 0, onSelected: requests.add),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Plugins'), findsNothing);
      expect(find.bySemanticsLabel('Plugins'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == 'Plugins',
        ),
        findsWidgets,
      );
      await tester.tap(find.bySemanticsLabel('Plugins'));
      await tester.pumpAndSettle();
      expect(requests, [pluginsNavDestination]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('increased contrast and reduced motion keep usable navigation', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        state,
        LiquidGlassMobileNav(selectedIndex: 0, onSelected: (_) {}),
        highContrast: true,
        reduceMotion: true,
      ),
    );
    await tester.pumpAndSettle();
    final bar = tester.widget<glass.GlassTabBar>(
      find.byType(glass.GlassTabBar),
    );
    expect(bar.magnification, 1);
    expect(bar.interactionBehavior, glass.GlassInteractionBehavior.none);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.bySemanticsLabel('Settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('frosted pills cap blur and allocate no zero-sigma backdrop', (
    tester,
  ) async {
    state.config.glassBlur = 30;
    await tester.pumpWidget(
      _host(
        state,
        const MobileGlassPill(style: 'blur', child: Text('Readable')),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<BackdropFilter>(find.byType(BackdropFilter)).filter,
      same(cachedGlassBlur(kMobileFloatingGlassMaxSigma)),
    );
    state.config.glassBlur = 0;
    await tester.pumpWidget(
      _host(
        state,
        const MobileGlassPill(
          key: ValueKey('zero-blur'),
          style: 'blur',
          child: Text('Readable'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
    state.config.glassBlur = 30;
    await tester.pumpWidget(
      _host(
        state,
        const MobileGlassFade(
          opacity: 0.5,
          child: MobileGlassPill(
            key: ValueKey('half-visible-blur'),
            style: 'blur',
            child: Text('Readable'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final filter = find.byType(BackdropFilter);
    expect(
      tester.widget<BackdropFilter>(filter).filter,
      same(cachedGlassBlur(kMobileFloatingGlassMaxSigma * 0.5)),
    );
    expect(
      find.ancestor(of: filter, matching: find.byType(Opacity)),
      findsNothing,
    );
    for (final style in ['liquid', 'blur']) {
      await tester.pumpWidget(
        _host(
          state,
          MobileGlassPill(style: style, child: const Text('Readable')),
          reduceMotion: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(glass.AdaptiveGlass), findsNothing);
      expect(find.text('Readable'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'pills inherit solid content and preserve drafts across material changes',
    (tester) async {
      var solid = false;
      var reduceMotion = false;
      var fade = 1.0;
      late StateSetter update;
      await tester.pumpWidget(
        _host(
          state,
          StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return glass.InheritedGlassSurfaceStyle(
                surfaceStyle: solid
                    ? glass.GlassSurfaceStyle.solid
                    : glass.GlassSurfaceStyle.glass,
                child: MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(disableAnimations: reduceMotion),
                  child: MobileGlassFade(
                    opacity: fade,
                    child: const MobileGlassPill(
                      child: TextField(key: ValueKey('persistent-pill-input')),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(glass.AdaptiveGlass), findsOneWidget);
      final field = find.byKey(const ValueKey('persistent-pill-input'));
      await tester.enterText(field, 'Uncommitted draft');
      await tester.tap(field);
      await tester.pumpAndSettle();
      final element = tester.element(field);
      final focus = tester
          .widget<EditableText>(find.byType(EditableText))
          .focusNode;
      expect(focus.hasFocus, isTrue);
      for (final next in [
        (false, true, 1.0),
        (true, false, 1.0),
        (false, false, 0.0),
        (false, false, 1.0),
      ]) {
        update(() {
          solid = next.$1;
          reduceMotion = next.$2;
          fade = next.$3;
        });
        await tester.pumpAndSettle();
        expect(tester.element(field), same(element));
        final editable = tester.widget<EditableText>(find.byType(EditableText));
        expect(editable.controller.text, 'Uncommitted draft');
        expect(editable.focusNode, same(focus));
        expect(focus.hasFocus, isTrue);
        final reason = 'solid=$solid, reduceMotion=$reduceMotion, fade=$fade';
        if (solid || reduceMotion || fade == 0) {
          expect(find.byType(glass.AdaptiveGlass), findsNothing, reason: reason);
          expect(find.byType(BackdropFilter), findsNothing, reason: reason);
        } else {
          expect(find.byType(glass.AdaptiveGlass), findsOneWidget, reason: reason);
        }
      }
      focus.unfocus();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('toolbar glass is library-owned and content can opt into solid', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        state,
        const MobileGlassPill(height: 44, child: Text('Navigation')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(glass.GlassContainer), findsOneWidget);
    expect(find.byType(OCLiquidGlassGroup), findsNothing);
    await tester.pumpWidget(
      _host(
        state,
        const MobileGlassPill(
          surfaceStyle: glass.GlassSurfaceStyle.solid,
          height: 44,
          child: Text('Content'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(glass.AdaptiveGlass), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('toolbar overflow has a full 44pt activation target', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        state,
        MobileSubPageTopBar(
          title: const Text('Configuration'),
          actions: [
            MobileGlassPillAction(
              icon: Icons.search,
              tooltip: 'Search',
              color: Colors.black,
              onTap: () {},
            ),
            MobileGlassPillAction(
              icon: Icons.add,
              tooltip: 'Add',
              color: Colors.black,
              onTap: () {},
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final trigger = find.byTooltip('More actions');
    expect(tester.getSize(trigger), const Size(44, 44));
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Collapse'), findsOneWidget);
    expect(find.bySemanticsLabel('Search'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byTooltip('More actions'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
