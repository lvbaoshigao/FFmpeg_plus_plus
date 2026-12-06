import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_mobile_nav.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_tab_bar/src/droplet_track.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _capture = ValueKey('hosted-capture');
const _capsule = ValueKey('hosted-test-capsule');

Widget _track() => MaterialApp(
  home: Center(
    child: RepaintBoundary(
      key: _capture,
      child: SizedBox(
        width: 312,
        height: 60,
        child: ColoredBox(
          color: const Color(0xFF164E8B),
          child: DropletTrack(
            slotCount: 3,
            selectedSlot: 1,
            onSlotSelected: (_) {},
            capsuleHeight: 52,
            minGlassHeight: 60,
            indicatorBuilder: (_, glass) => const SizedBox.expand(),
            indicatorBelowBuilder: (_, glass) =>
                const SizedBox.expand(key: _capsule),
            itemBuilder: (_, slot, active) => Center(
              child: SizedBox(
                width: 52,
                height: 20,
                child: ColoredBox(
                  color: active
                      ? const Color(0xFF20D060)
                      : const Color(0xFFE02028),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('hosted pressure lens leaves no inactive icon silhouette', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_track());
    await tester.pumpAndSettle();
    final press = await tester.startGesture(
      tester.getCenter(find.byType(DropletTrack)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(RawMagnifier), findsOneWidget);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_capture),
    );
    final colors = (await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      try {
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        var red = 0;
        var green = 0;
        final y = image.height ~/ 2;
        // The active middle item must completely cover its inactive counterpart.
        // A lens between those rows enlarges only the red layer and leaves a halo.
        for (var x = 2 * 105; x < 2 * 207; x++) {
          final i = (y * image.width + x) * 4;
          final r = bytes.getUint8(i);
          final g = bytes.getUint8(i + 1);
          if (r > 170 && g < 80) red++;
          if (g > 150 && r < 100) green++;
        }
        return (red: red, green: green);
      } finally {
        image.dispose();
      }
    }))!;
    expect(colors.red, 0);
    expect(colors.green, greaterThan(100));
    await press.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('hosted release after a paused drag has no stale velocity kick', (
    tester,
  ) async {
    await tester.pumpWidget(_track());
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(
      tester.getCenter(find.byType(DropletTrack)),
    );
    await tester.pump();
    await drag.moveBy(
      const Offset(20, 0),
      timeStamp: const Duration(milliseconds: 16),
    );
    await drag.moveBy(
      const Offset(45, 0),
      timeStamp: const Duration(milliseconds: 24),
    );
    await tester.pump(const Duration(milliseconds: 500));
    final before = tester.getCenter(find.byKey(_capsule)).dx;
    final rest = tester.getCenter(find.byType(DropletTrack)).dx;
    expect(before, greaterThan(rest + 20));
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.getCenter(find.byKey(_capsule)).dx, lessThan(before));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.byKey(_capsule)).dx, closeTo(rest, 0.1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'opted-in shared native bar preserves intercept and survives removal during hold',
    (tester) async {
      final previous = debugIsMobilePlatformOverride;
      debugIsMobilePlatformOverride = true;
      final state = AppState();
      state.config
        ..language = 'en'
        ..navStyle = 'liquid'
        ..selectionIndicatorStyle = 'liquid'
        ..mobileNavLiquidGlassEnabled = true;
      addTearDown(() {
        state.dispose();
        debugIsMobilePlatformOverride = previous;
      });
      final callbacks = <int>[];
      final intercepted = <int>[];
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            builder: (context, child) => AppGlassTheme(child: child!),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: AppLiquidTabBar(
                  currentIndex: 0,
                  onTap: callbacks.add,
                  onTapIntercept: (index) {
                    intercepted.add(index);
                    return index == 1;
                  },
                  items: const [
                    LiquidGlassTabItem(
                      icon: Icon(Icons.folder),
                      label: 'Projects',
                    ),
                    LiquidGlassTabItem(icon: Icon(Icons.add), label: 'Action'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder item(String name) => find.bySemanticsLabel(name);
      final bar = find.byKey(const ValueKey('app-library-glass-tab-bar'));
      final lens = find.byWidgetPredicate(
        (widget) =>
            widget is glass.AnimatedGlassIndicator &&
            widget.paintGlass &&
            !widget.paintBackground,
      );
      expect(tester.widget(bar), isA<glass.GlassTabBar>());
      expect(find.byType(DropletTrack), findsNothing);
      final press = await tester.startGesture(tester.getCenter(item('Action')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 64));
      expect(find.byType(RawMagnifier), findsNothing);
      expect(
        tester.widget<glass.AnimatedGlassIndicator>(lens).thickness,
        greaterThan(0),
      );
      expect(callbacks, isEmpty);
      await press.up();
      await tester.pumpAndSettle();
      expect(intercepted, [1]);
      expect(callbacks, isEmpty);
      expect(tester.widget<glass.GlassTabBar>(bar).selectedIndex, 0);
      expect(
        tester.getSemantics(item('Projects')).flagsCollection.isSelected,
        ui.Tristate.isTrue,
      );
      expect(
        tester.getSemantics(item('Action')).flagsCollection.isSelected,
        ui.Tristate.isFalse,
      );
      final sameIndex = await tester.startGesture(
        tester.getCenter(item('Projects')),
      );
      await tester.pumpAndSettle();
      // The official bar confirms on down, and release must not report twice.
      expect(callbacks, [0]);
      await sameIndex.up();
      await tester.pumpAndSettle();
      expect(callbacks, [0]);
      expect(intercepted, [1, 0]);
      final removed = await tester.startGesture(
        tester.getCenter(item('Action')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      await tester.pumpWidget(const SizedBox.shrink());
      await removed.up();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(callbacks, [0]);
      expect(intercepted, [1, 0]);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
