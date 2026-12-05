import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _captureKey = ValueKey('capsule-material-capture');
const _surfaceKey = ValueKey('capsule-material-surface');
const _selectionKey = ValueKey('capsule-material-selection');
const _warm = Color(0xFFE0A040);
const _cool = Color(0xFF3098D8);

Widget _host(
  ValueNotifier<bool> swapped, {
  required Brightness brightness,
  bool highContrast = false,
  Widget child = const SizedBox.expand(),
}) => MaterialApp(
  theme: ThemeData(brightness: brightness),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      highContrast: highContrast,
      disableAnimations: false,
      accessibleNavigation: false,
    ),
    child: child!,
  ),
  home: Center(
    child: RepaintBoundary(
      key: _captureKey,
      child: SizedBox(
        width: 360,
        height: 160,
        child: Stack(
          children: [
            Positioned.fill(
              // Only the scene rebuilds when swapped changes. The surface and
              // its cached material tree remain mounted above the live scene.
              child: ValueListenableBuilder<bool>(
                valueListenable: swapped,
                builder: (context, reverse, child) => Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: ColoredBox(color: reverse ? _cool : _warm)),
                    Expanded(child: ColoredBox(color: reverse ? _warm : _cool)),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 24,
              top: 48,
              width: 312,
              height: 64,
              child: MobileGlassSurface(
                key: _surfaceKey,
                borderRadius: BorderRadius.circular(32),
                tuning: const GlassTuning(),
                opacity: 0.7,
                liquid: true,
                translucent: true,
                child: child,
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);

Widget _selection(String style) => Center(
  child: SizedBox(
    width: 160,
    height: 48,
    child: MobileGlassSelection(
      key: _selectionKey,
      radius: 24,
      style: style,
      translucent: true,
    ),
  ),
);

class _Pixels {
  const _Pixels(this.bytes, this.width);

  final ByteData bytes;
  final int width;

  Color at(int x, int y) {
    final offset = (y * width + x) * 4;
    return Color.fromARGB(
      bytes.getUint8(offset + 3),
      bytes.getUint8(offset),
      bytes.getUint8(offset + 1),
      bytes.getUint8(offset + 2),
    );
  }
}

Future<_Pixels> _capture(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      return _Pixels(
        (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!,
        image.width,
      );
    } finally {
      image.dispose();
    }
  }))!;
}

double _difference(Color a, Color b) =>
    ((a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs()) / 3;

double _brightness(Color color) => (color.r + color.g + color.b) / 3;

BoxDecoration _selectionDecoration(WidgetTester tester) =>
    tester
            .widget<DecoratedBox>(
              find.descendant(
                of: find.byKey(_selectionKey),
                matching: find.byType(DecoratedBox),
              ),
            )
            .decoration
        as BoxDecoration;

void _prepareView(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 240);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  bool? previousMobileOverride;

  setUp(() {
    previousMobileOverride = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
  });

  tearDown(() {
    debugIsMobilePlatformOverride = previousMobileOverride;
  });

  for (final brightness in Brightness.values) {
    testWidgets('capsule keeps a live, softened scene in $brightness', (
      tester,
    ) async {
      _prepareView(tester);
      final swapped = ValueNotifier(false);
      addTearDown(swapped.dispose);
      await tester.pumpWidget(_host(swapped, brightness: brightness));
      final retainedState = tester.state(find.byKey(_surfaceKey));
      final before = await _capture(tester);
      final sourceContrast = _difference(
        before.at(100, 16),
        before.at(260, 16),
      );
      final glassContrast = _difference(before.at(100, 80), before.at(260, 80));

      expect(sourceContrast, greaterThan(0.30));
      expect(
        glassContrast,
        greaterThan(sourceContrast * 0.65),
        reason: 'Background colors must remain recognizable through the wash.',
      );
      for (final x in [100, 260]) {
        expect(
          _brightness(before.at(x, 80)),
          greaterThan(_brightness(before.at(x, 16)) - 0.06),
          reason:
              'The capsule must not turn a mid-tone scene into dark chrome.',
        );
      }
      // These samples straddle the same sharp split as the exposed control.
      // Tint alone preserves its jump; a live blur mixes neighboring colors.
      expect(
        _difference(before.at(178, 80), before.at(182, 80)),
        lessThan(glassContrast * 0.70),
        reason: 'Glass must soften background detail, not just tint it.',
      );

      swapped.value = true;
      await tester.pump();
      final after = await _capture(tester);
      expect(tester.state(find.byKey(_surfaceKey)), same(retainedState));
      for (final x in [100, 260]) {
        expect(
          _difference(after.at(x, 80), before.at(x, 80)),
          greaterThan(sourceContrast * 0.60),
          reason: 'The same mounted capsule must follow a background repaint.',
        );
        expect(
          _difference(after.at(x, 80), before.at(360 - x, 80)),
          lessThan(0.10),
          reason: 'The newly underlying color must appear inside the glass.',
        );
      }
    });

    testWidgets('selection stays clear and borderless in $brightness', (
      tester,
    ) async {
      _prepareView(tester);
      final swapped = ValueNotifier(false);
      addTearDown(swapped.dispose);
      for (final style in ['theme', 'liquid', 'blur', 'outline']) {
        await tester.pumpWidget(
          _host(swapped, brightness: brightness, child: _selection(style)),
        );
        expect(_selectionDecoration(tester).border, isNull, reason: style);
      }

      await tester.pumpWidget(
        _host(swapped, brightness: brightness, child: _selection('theme')),
      );
      final clear = await _capture(tester);
      expect(
        _difference(clear.at(140, 80), clear.at(220, 80)),
        greaterThan(_difference(clear.at(140, 16), clear.at(220, 16)) * 0.50),
        reason: 'Selection must retain the scene already sampled by its track.',
      );
      expect(
        _brightness(clear.at(140, 56)),
        lessThanOrEqualTo(_brightness(clear.at(140, 60)) + 0.04),
        reason: 'The selection edge must not add a bright outlined contour.',
      );

      await tester.pumpWidget(
        _host(
          swapped,
          brightness: brightness,
          highContrast: true,
          child: _selection('outline'),
        ),
      );
      final solid = _selectionDecoration(tester);
      expect(solid.color!.a, 1);
      expect(solid.border!.top.color.a, 1);
      expect(solid.border!.top.width, greaterThanOrEqualTo(1.5));
      final accessible = await _capture(tester);
      expect(
        _difference(accessible.at(140, 80), accessible.at(220, 80)),
        lessThan(0.01),
        reason: 'High contrast keeps the selection solid across the scene.',
      );
    });
  }
}
