import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/app_slider.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _capture = Key('progress track');
const _width = 240;
const _fill = Color(0xFF00009C);

typedef _Pixels = ({int width, int height, ByteData data});

AppState _state() {
  final state = AppState();
  addTearDown(state.dispose);
  return state;
}

Future<void> _mount(
  WidgetTester tester,
  AppState state, {
  double? value,
  bool reduceMotion = false,
  TextDirection direction = TextDirection.ltr,
  ColorScheme? scheme,
}) => tester.pumpWidget(
  ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: ThemeData(
        colorScheme:
            scheme ??
            const ColorScheme.dark(
              onSurface: Colors.white,
              surface: Colors.black,
            ),
      ),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: _capture,
                child: SizedBox(
                  width: _width.toDouble(),
                  child: AppProgressBar(
                    value: value,
                    color: _fill,
                    backgroundColor: Colors.black,
                    semanticsLabel: 'Transfer',
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  ),
);

Future<_Pixels> _raster(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_capture),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return (width: image.width, height: image.height, data: data!);
    } finally {
      image.dispose();
    }
  }))!;
}

Color _pixel(_Pixels pixels, int x, int y) {
  final int index = (y * pixels.width + x) * 4;
  return Color.fromARGB(
    pixels.data.getUint8(index + 3),
    pixels.data.getUint8(index),
    pixels.data.getUint8(index + 1),
    pixels.data.getUint8(index + 2),
  );
}

void _expectNoHighlight(_Pixels pixels) {
  expect(
    Iterable<int>.generate(
      pixels.width * pixels.height,
    ).every((pixel) => pixels.data.getUint8(pixel * 4) == 0),
    isTrue,
    reason: 'The progress segment is plain theme color, without a highlight.',
  );
}

bool _hasFill(_Pixels pixels) => Iterable<int>.generate(
  pixels.width * pixels.height,
).any((pixel) => pixels.data.getUint8(pixel * 4 + 2) > 0);

bool _differs(_Pixels a, _Pixels b) {
  final aBytes = a.data.buffer.asUint8List();
  final bBytes = b.data.buffer.asUint8List();
  if (aBytes.length != bBytes.length) return true;
  for (var i = 0; i < aBytes.length; i++) {
    if (aBytes[i] != bBytes[i]) return true;
  }
  return false;
}

void _expectDonut(
  _Pixels pixels,
  double value, {
  required bool rtl,
  Color ringColor = Colors.white,
  Color holeColor = Colors.black,
}) {
  final int x = (_width * (rtl ? 1 - value : value)).round();
  final int y = pixels.height ~/ 2;
  expect(_pixel(pixels, x, y), holeColor);
  expect(_pixel(pixels, x, y + 6), ringColor);
}

void main() {
  group('AppProgressBar donut progress', () {
    for (final direction in TextDirection.values) {
      final bool rtl = direction == TextDirection.rtl;

      testWidgets('determinate progress has a neutral donut in $direction', (
        tester,
      ) async {
        await _mount(
          tester,
          _state(),
          value: 0.62,
          direction: direction,
          reduceMotion: true,
        );
        await tester.pumpAndSettle();
        final pixels = await _raster(tester);
        _expectDonut(pixels, 0.62, rtl: rtl);
        final fillX = rtl ? _width - 16 : 16;
        expect(_pixel(pixels, fillX, pixels.height ~/ 2), _fill);
        expect(
          _hasFill(pixels),
          isTrue,
          reason: 'Custom progress fill color remains intact.',
        );

        final data = tester
            .getSemantics(find.bySemanticsLabel('Transfer'))
            .getSemanticsData();
        expect(data.label, 'Transfer');
        expect(data.value, '62%');
        expect(tester.binding.transientCallbackCount, 0);
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets(
        'indeterminate progress remains simple and moves in $direction',
        (tester) async {
          await _mount(tester, _state(), direction: direction);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 900));
          final first = await _raster(tester);
          _expectNoHighlight(first);
          expect(_hasFill(first), isTrue);

          await tester.pump(const Duration(milliseconds: 350));
          final moved = await _raster(tester);
          _expectNoHighlight(moved);
          expect(_differs(first, moved), isTrue);
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }

    testWidgets('determinate donut repaints when neutral theme color changes', (
      tester,
    ) async {
      final state = _state();
      const lightRing = ColorScheme.dark(
        onSurface: Colors.white,
        surface: Colors.black,
      );
      const dimRing = ColorScheme.dark(
        onSurface: Color(0xFF888888),
        surface: Colors.black,
      );

      await _mount(
        tester,
        state,
        value: 0.62,
        reduceMotion: true,
        scheme: lightRing,
      );
      await tester.pumpAndSettle();
      var pixels = await _raster(tester);
      _expectDonut(pixels, 0.62, rtl: false);
      final customPaintFinder = find.descendant(
        of: find.byKey(_capture),
        matching: find.byType(CustomPaint),
      );
      final oldRender = tester.renderObject<RenderCustomPaint>(
        customPaintFinder,
      );
      final oldPainter = oldRender.painter!;

      await _mount(
        tester,
        state,
        value: 0.62,
        reduceMotion: true,
        scheme: dimRing,
      );
      await tester.pumpAndSettle();
      pixels = await _raster(tester);
      _expectDonut(
        pixels,
        0.62,
        rtl: false,
        ringColor: const Color(0xFF888888),
      );
      final newRender = tester.renderObject<RenderCustomPaint>(
        customPaintFinder,
      );
      expect(identical(oldRender, newRender), isTrue);
      expect(newRender.painter!.shouldRepaint(oldPainter), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('reduced-motion indeterminate feedback is static and visible', (
      tester,
    ) async {
      await _mount(tester, _state(), reduceMotion: true);
      final initial = await _raster(tester);
      _expectNoHighlight(initial);
      expect(_hasFill(initial), isTrue);
      await tester.pump(const Duration(seconds: 3));
      final later = await _raster(tester);
      expect(
        later.data.buffer.asUint8List(),
        initial.data.buffer.asUint8List(),
      );
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('indeterminate animation stops and resumes cleanly', (
      tester,
    ) async {
      final state = _state();
      for (final reduceMotion in [false, true, false, true, false]) {
        await _mount(tester, state, reduceMotion: reduceMotion);
        await tester.pump();
        if (!reduceMotion) {
          // The indeterminate segment starts just outside the leading edge.
          await tester.pump(const Duration(milliseconds: 300));
        }
        final pixels = await _raster(tester);
        _expectNoHighlight(pixels);
        expect(_hasFill(pixels), isTrue);
        expect(
          tester.binding.transientCallbackCount,
          reduceMotion ? 0 : greaterThan(0),
        );
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
