import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/app_slider.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _capture = Key('slider track');
const _width = 300.0;
const _fill = Color(0xFF00009C);
const _initialRange = RangeValues(0.2, 0.7);

typedef _Pixels = ({int width, int height, ByteData data});

AppState _state() {
  final state = AppState()..config.settingsGlassMode = 'solid';
  addTearDown(state.dispose);
  return state;
}

Future<void> _mount(
  WidgetTester tester,
  AppState state,
  Widget child, {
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
              primary: _fill,
              surface: Colors.black,
              surfaceContainerHighest: Colors.black,
              outlineVariant: Colors.black,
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
                child: ColoredBox(
                  color: Colors.black,
                  child: SizedBox(width: _width, child: child),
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

double _headX(double value, {bool rtl = false}) =>
    2 + (_width - 4) * (rtl ? 1 - value : value);

void _expectDonut(
  _Pixels pixels,
  double value, {
  required Color ringColor,
  required Color holeColor,
  bool rtl = false,
}) {
  final int x = _headX(value, rtl: rtl).round();
  final int centerY = pixels.height ~/ 2;
  expect(_pixel(pixels, x, centerY), holeColor);
  expect(_pixel(pixels, x, centerY + 6), ringColor);
}

void _expectNeutralRing(_Pixels pixels, double value) {
  final pixel = _pixel(pixels, _headX(value).round(), pixels.height ~/ 2 + 6);
  expect(pixel.r, pixel.g);
  expect(pixel.g, pixel.b);
}

void main() {
  group('AppSlider donut thumb', () {
    testWidgets('single slider ring follows the dragged value', (tester) async {
      await _mount(
        tester,
        _state(),
        AppSlider(value: 0.4, color: _fill, onChanged: (_) {}),
      );
      await tester.pumpAndSettle();
      final slider = find.byType(Slider);
      final rect = tester.getRect(slider);
      final gesture = await tester.startGesture(
        Offset(rect.left + _headX(0.4), rect.center.dy),
      );
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();

      final value = tester.widget<Slider>(slider).value;
      expect(value, greaterThan(0.4));
      _expectDonut(
        await _raster(tester),
        value,
        ringColor: Colors.white,
        holeColor: Colors.black,
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('range slider displays and moves both donut handles', (
      tester,
    ) async {
      await _mount(
        tester,
        _state(),
        AppRangeSlider(values: _initialRange, color: _fill, onChanged: (_) {}),
      );
      await tester.pumpAndSettle();
      final range = find.byType(RangeSlider);
      var values = tester.widget<RangeSlider>(range).values;
      var pixels = await _raster(tester);
      _expectDonut(
        pixels,
        values.start,
        ringColor: Colors.white,
        holeColor: Colors.black,
      );
      _expectDonut(
        pixels,
        values.end,
        ringColor: Colors.white,
        holeColor: Colors.black,
      );

      final rect = tester.getRect(range);
      final startGesture = await tester.startGesture(
        Offset(rect.left + _headX(values.start), rect.center.dy),
      );
      await startGesture.moveBy(const Offset(-32, 0));
      await tester.pump();
      values = tester.widget<RangeSlider>(range).values;
      expect(values.start, lessThan(_initialRange.start));
      pixels = await _raster(tester);
      _expectDonut(
        pixels,
        values.start,
        ringColor: Colors.white,
        holeColor: Colors.black,
      );
      await startGesture.up();
      await tester.pumpAndSettle();

      values = tester.widget<RangeSlider>(range).values;
      final endGesture = await tester.startGesture(
        Offset(rect.left + _headX(values.end), rect.center.dy),
      );
      await endGesture.moveBy(const Offset(32, 0));
      await tester.pump();
      values = tester.widget<RangeSlider>(range).values;
      expect(values.end, greaterThan(_initialRange.end));
      pixels = await _raster(tester);
      _expectDonut(
        pixels,
        values.end,
        ringColor: Colors.white,
        holeColor: Colors.black,
      );
      await endGesture.up();
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      'disabled single and range donuts stay neutral on a saturated theme',
      (tester) async {
        final state = _state();
        const scheme = ColorScheme.dark(
          primary: _fill,
          onSurface: Color(0xFFFF1870),
          surface: Colors.black,
          surfaceContainerHighest: Colors.black,
          outlineVariant: Colors.black,
        );
        await _mount(
          tester,
          state,
          const AppSlider(value: 0.4, color: _fill),
          reduceMotion: true,
          scheme: scheme,
        );
        await tester.pumpAndSettle();
        var pixels = await _raster(tester);
        _expectNeutralRing(pixels, 0.4);

        await _mount(
          tester,
          state,
          const AppRangeSlider(values: _initialRange, color: _fill),
          reduceMotion: true,
          scheme: scheme,
        );
        await tester.pumpAndSettle();
        pixels = await _raster(tester);
        _expectNeutralRing(pixels, _initialRange.start);
        _expectNeutralRing(pixels, _initialRange.end);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'donut colors follow light and dark themes with reduce motion',
      (tester) async {
        const schemes = [
          ColorScheme.light(
            primary: Color(0xFF555555),
            onSurface: Colors.black,
            surface: Colors.white,
            surfaceContainerHighest: Color(0xFFF2F2F2),
            outlineVariant: Color(0xFF777777),
          ),
          ColorScheme.dark(
            primary: Color(0xFFBDBDBD),
            onSurface: Colors.white,
            surface: Colors.black,
            surfaceContainerHighest: Colors.black,
            outlineVariant: Color(0xFF777777),
          ),
        ];
        for (final scheme in schemes) {
          await _mount(
            tester,
            _state(),
            AppSlider(value: 0.4, onChanged: (_) {}),
            reduceMotion: true,
            scheme: scheme,
          );
          await tester.pumpAndSettle();
          _expectDonut(
            await _raster(tester),
            0.4,
            ringColor: scheme.onSurface,
            holeColor: scheme.surface,
          );
          expect(tester.binding.transientCallbackCount, 0);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );
  });
}
