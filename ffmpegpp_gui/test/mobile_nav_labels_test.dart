import 'dart:convert';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_mobile_nav.dart';
import 'package:ffmpegpp_gui/widgets/mobile_bottom_nav.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_tab_bar/liquid_glass_tab_bar.dart'
    show LiquidGlassTabBar;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Widget _host(AppState state, Widget child, {double textScale = 1}) =>
    ChangeNotifierProvider<AppState>(
      // The fixture owns AppState: unmounting must dispose its save debounce
      // before Flutter verifies that no timers survived the widget tree.
      create: (_) => state,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: Align(alignment: Alignment.bottomCenter, child: child),
        ),
      ),
    );

// The hosted lens uses material_ui Tooltip; match that widget directly.
Finder _navTooltip(String label) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && widget.message == label,
);

Future<void> _dragBetween(
  WidgetTester tester,
  Finder first,
  Finder last,
) async {
  final gesture = await tester.startGesture(tester.getCenter(first));
  await gesture.moveBy(const Offset(20, 0));
  await gesture.moveTo(tester.getCenter(last));
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  group('mobile navigation preferences', () {
    test('labels remain visible for defaults and older configurations', () {
      expect(AppConfig().mobileNavHideLabels, isFalse);
      expect(AppConfig.fromJson({}).mobileNavHideLabels, isFalse);
      expect(AppConfig().mobileNavLiquidGlassEnabled, isFalse);
      expect(AppConfig.fromJson({}).mobileNavLiquidGlassEnabled, isFalse);
      for (final invalid in <dynamic>[null, 1, 'true', [], {}]) {
        final restored = AppConfig.fromJson({
          'language': 'en',
          'mobile_nav_hide_labels': invalid,
          'mobile_nav_liquid_glass_enabled': invalid,
        });
        expect(restored.mobileNavHideLabels, isFalse);
        expect(restored.mobileNavLiquidGlassEnabled, isFalse);
        expect(restored.language, 'en');
      }
    });

    test('liquid navigation opt-in survives JSON persistence', () {
      for (final enabled in [true, false]) {
        final config = AppConfig(mobileNavLiquidGlassEnabled: enabled);
        final json =
            jsonDecode(jsonEncode(config.toJson())) as Map<String, dynamic>;
        expect(json['mobile_nav_liquid_glass_enabled'], enabled);
        expect(AppConfig.fromJson(json).mobileNavLiquidGlassEnabled, enabled);
      }
    });

    test(
      'icon-only preference survives JSON persistence in both directions',
      () {
        for (final hideLabels in [true, false]) {
          final config = AppConfig(mobileNavHideLabels: hideLabels);
          final json =
              jsonDecode(jsonEncode(config.toJson())) as Map<String, dynamic>;
          expect(json['mobile_nav_hide_labels'], hideLabels);
          expect(AppConfig.fromJson(json).mobileNavHideLabels, hideLabels);
        }
      },
    );

    test('retired particle keys are ignored and never serialized again', () {
      for (final legacyValue in <dynamic>[true, false, 'obsolete', {}, null]) {
        final restored = AppConfig.fromJson({
          'language': 'en',
          'dark_mode': false,
          'mobile_nav_hide_labels': true,
          'slider_particles': legacyValue,
          'slider_stars': legacyValue,
        });
        expect(restored.language, 'en');
        expect(restored.darkMode, isFalse);
        expect(restored.mobileNavHideLabels, isTrue);
        expect(restored.toJson(), isNot(contains('slider_particles')));
        expect(restored.toJson(), isNot(contains('slider_stars')));
      }
    });
  });

  group('mobile icon-only destinations', () {
    late AppState state;
    bool? previousMobileOverride;

    setUp(() {
      previousMobileOverride = debugIsMobilePlatformOverride;
      debugIsMobilePlatformOverride = true;
      state = AppState();
      state.config
        ..language = 'en'
        ..navStyle = 'gray';
    });

    tearDown(() {
      state.dispose();
      debugIsMobilePlatformOverride = previousMobileOverride;
    });

    for (final navStyle in ['theme', 'gray', 'blur', 'liquid']) {
      for (final indicatorStyle in ['theme', 'liquid']) {
        testWidgets(
          '$navStyle surface / $indicatorStyle indicator updates labels and preserves gestures',
          (tester) async {
            tester.view.physicalSize = const Size(360, 780);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            state.config
              ..navStyle = navStyle
              ..selectionIndicatorStyle = indicatorStyle
              ..mobileNavLiquidGlassEnabled =
                  navStyle == 'liquid' && indicatorStyle == 'liquid';
            final selections = <int>[];
            var selected = 0;
            await tester.pumpWidget(
              _host(
                state,
                StatefulBuilder(
                  builder: (context, setState) => LiquidGlassMobileNav(
                    selectedIndex: selected,
                    onSelected: (destination) {
                      selections.add(destination);
                      setState(() => selected = destination);
                    },
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.text('Projects'), findsWidgets);
            final element = tester.element(find.byType(LiquidGlassMobileNav));

            await state.updateConfig(
              (config) => config..mobileNavHideLabels = true,
            );
            await tester.pumpAndSettle();
            expect(
              tester.element(find.byType(LiquidGlassMobileNav)),
              same(element),
            );
            for (final label in ['Projects', 'Queue', 'Configs', 'Settings']) {
              expect(find.text(label), findsNothing);
              expect(_navTooltip(label), findsWidgets);
              expect(find.bySemanticsLabel(label), findsWidgets);
            }
            if (navStyle == 'liquid' && indicatorStyle == 'liquid') {
              expect(find.byType(LiquidGlassTabBar), findsOneWidget);
            } else {
              expect(find.byType(LiquidGlassTabBar), findsNothing);
            }

            await tester.tap(_navTooltip('Queue').first);
            await tester.pumpAndSettle();
            expect(selections, [1]);
            await _dragBetween(
              tester,
              _navTooltip('Projects').first,
              _navTooltip('Settings').first,
            );
            expect(selections.last, settingsNavDestination);

            await state.updateConfig(
              (config) => config..mobileNavHideLabels = false,
            );
            await tester.pumpAndSettle();
            expect(find.text('Settings'), findsWidgets);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox());
          },
        );
      }
    }

    testWidgets('hidden plugin label retains its stable destination ID', (
      tester,
    ) async {
      state.config
        ..mobileNavHideLabels = true
        ..pluginsEnabled = true;
      final selections = <int>[];
      await tester.pumpWidget(
        _host(
          state,
          LiquidGlassMobileNav(selectedIndex: 0, onSelected: selections.add),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Plugins'), findsNothing);
      expect(find.bySemanticsLabel('Plugins'), findsOneWidget);
      await tester.tap(_navTooltip('Plugins'));
      await tester.pumpAndSettle();
      expect(selections, [pluginsNavDestination]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'large text fallback remains named, tappable and free of label overflow',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        state.config
          ..mobileNavHideLabels = true
          ..pluginsEnabled = true
          ..selectionIndicatorStyle = 'liquid';
        final selections = <int>[];
        await tester.pumpWidget(
          _host(
            state,
            LiquidGlassMobileNav(selectedIndex: 0, onSelected: selections.add),
            textScale: 3,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LiquidGlassTabBar), findsNothing);
        expect(find.text('Settings'), findsNothing);
        tester.semantics.tap(find.semantics.byLabel('Settings'));
        await tester.pumpAndSettle();
        expect(selections, [settingsNavDestination]);
        expect(
          tester.getSize(find.byKey(const ValueKey('app-tab-3'))).height,
          greaterThanOrEqualTo(44),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'rail updates in place and preserves semantics, keyboard and drag',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final selections = <int>[];
        await tester.pumpWidget(
          _host(
            state,
            MobileNavRail(
              selectedIndex: 0,
              placement: MobileNavPlacement.left,
              onSelected: selections.add,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final element = tester.element(find.byType(MobileNavRail));
        expect(find.text('Queue'), findsOneWidget);
        await state.updateConfig(
          (config) => config..mobileNavHideLabels = true,
        );
        await tester.pumpAndSettle();
        expect(tester.element(find.byType(MobileNavRail)), same(element));
        expect(find.text('Queue'), findsNothing);
        expect(_navTooltip('Queue'), findsOneWidget);
        tester.semantics.tap(find.semantics.byLabel('Queue'));
        await tester.pump();
        expect(selections, [1]);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(selections.last, 0);
        final first = find.byKey(const ValueKey('mobile-rail-item-0'));
        final last = find.byKey(const ValueKey('mobile-rail-item-3'));
        await tester.tap(last);
        await tester.pumpAndSettle();
        expect(selections.last, settingsNavDestination);
        final gesture = await tester.startGesture(tester.getCenter(first));
        await gesture.moveBy(const Offset(0, 20));
        await gesture.moveTo(tester.getCenter(last));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(selections.last, settingsNavDestination);
        expect(tester.getSize(last).height, greaterThanOrEqualTo(44));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'flat fallback hides labels without losing the tooltip or tap',
      (tester) async {
        debugIsMobilePlatformOverride = false;
        state.config
          ..navStyle = 'theme'
          ..mobileNavHideLabels = true;
        final selections = <int>[];
        await tester.pumpWidget(
          _host(
            state,
            LiquidGlassMobileNav(selectedIndex: 0, onSelected: selections.add),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Queue'), findsNothing);
        expect(_navTooltip('Queue'), findsOneWidget);
        expect(find.bySemanticsLabel('Queue'), findsOneWidget);
        await tester.tap(_navTooltip('Queue'));
        await tester.pumpAndSettle();
        expect(selections, [1]);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('main-nav preference does not hide subpage tab labels', (
      tester,
    ) async {
      state.config.mobileNavHideLabels = true;
      await tester.pumpWidget(
        _host(
          state,
          AppLiquidTabBar(
            currentIndex: 0,
            onTap: (_) {},
            items: const [
              LiquidGlassTabItem(icon: Icon(Icons.info), label: 'Basic'),
              LiquidGlassTabItem(icon: Icon(Icons.list), label: 'Models'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Basic'), findsOneWidget);
      expect(find.text('Models'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
