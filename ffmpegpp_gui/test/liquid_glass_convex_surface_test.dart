import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_nav_motion.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _captureKey = ValueKey('convex-surface-capture');
const _surfaceKey = ValueKey('convex-production-surface');
const _pointerKey = ValueKey('convex-surface-pointer');
const _lensKey = ValueKey('app-tab-backdrop-lens');
const _viewSize = Size(480, 280);
const _surfaceSize = Size(312, 60);
const _referenceViewSize = Size(720, 320);
const _referenceSurfaceSize = Size(600, 104);
const _contentInsets = EdgeInsets.symmetric(horizontal: 6, vertical: 4);
const _markerRect = Rect.fromLTWH(144, 2, 40, 56);
const _foregroundRect = Rect.fromLTWH(152, 24, 8, 12);
const _foregroundColor = Color(0xFF28D860);
const _sceneShift = 8.0;

// This fixture retains the production blur, wash, pressure selection, and lens.
// Only the scene below it rebuilds when backgroundShift changes.
class _SurfaceHarness extends StatefulWidget {
  const _SurfaceHarness({
    required this.origin,
    required this.backgroundShift,
    this.brightness = Brightness.light,
    this.referenceFont,
  });

  final Offset origin;
  final ValueNotifier<double> backgroundShift;
  final Brightness brightness;
  final String? referenceFont;

  bool get reference => referenceFont != null;
  Size get viewSize => reference ? _referenceViewSize : _viewSize;
  Size get surfaceSize => reference ? _referenceSurfaceSize : _surfaceSize;

  @override
  State<_SurfaceHarness> createState() => _SurfaceHarnessState();
}

class _SurfaceHarnessState extends State<_SurfaceHarness>
    with TickerProviderStateMixin {
  late final GlassNavMotion _motion = GlassNavMotion(
    vsync: this,
    selectedIndex: 1,
  );

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.surfaceSize;
    final selectionSize = Size((size.width - 12) / 3, size.height - 8);
    return MaterialApp(
      theme: ThemeData(brightness: widget.brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(highContrast: false, disableAnimations: false),
        child: child!,
      ),
      home: Align(
        alignment: Alignment.topLeft,
        child: RepaintBoundary(
          key: _captureKey,
          child: SizedBox.fromSize(
            size: widget.viewSize,
            child: Stack(
              children: [
                Positioned.fill(
                  child: ValueListenableBuilder<double>(
                    valueListenable: widget.backgroundShift,
                    builder: (context, shift, child) => CustomPaint(
                      painter: _ScenePainter(
                        origin: widget.origin,
                        surfaceSize: size,
                        shift: shift,
                        referenceFont: widget.referenceFont,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: widget.origin.dx,
                  top: widget.origin.dy,
                  width: size.width,
                  height: size.height,
                  child: Listener(
                    key: _pointerKey,
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (event) =>
                        _motion.press(event.pointer, 1, 0.5),
                    onPointerUp: (event) => _motion.release(event.pointer),
                    onPointerCancel: (event) => _motion.release(event.pointer),
                    child: MobileGlassSurface(
                      key: _surfaceKey,
                      borderRadius: BorderRadius.circular(size.height / 2),
                      // Pixel assertions use the normal sigma-8 surface. Only
                      // the optional readable reference uses the clear preset.
                      tuning: widget.reference
                          ? const GlassTuning(blur: 2)
                          : const GlassTuning(),
                      opacity: 0.7,
                      liquid: true,
                      translucent: true,
                      backdropLens: GlassNavLens(
                        motion: _motion,
                        itemCount: 3,
                        contentInsets: _contentInsets,
                        rtl: false,
                      ),
                      child: AnimatedBuilder(
                        animation: _motion,
                        child: widget.reference
                            ? const SizedBox.shrink()
                            : Positioned.fromRect(
                                rect: _foregroundRect,
                                child: const ColoredBox(
                                  color: _foregroundColor,
                                ),
                              ),
                        builder: (context, foreground) => Stack(
                          fit: StackFit.expand,
                          children: [
                            Positioned.fromRect(
                              rect: Rect.fromCenter(
                                center: size.center(Offset.zero),
                                width: selectionSize.width,
                                height: selectionSize.height,
                              ),
                              child: MobileGlassSelection(
                                radius: selectionSize.height / 2,
                                style: 'theme',
                                translucent: true,
                                activation: _motion.pressure,
                              ),
                            ),
                            foreground!,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScenePainter extends CustomPainter {
  const _ScenePainter({
    required this.origin,
    required this.surfaceSize,
    required this.shift,
    this.referenceFont,
  });

  final Offset origin;
  final Size surfaceSize;
  final double shift;
  final String? referenceFont;

  @override
  void paint(Canvas canvas, Size size) {
    final reference = referenceFont != null;
    canvas.drawColor(
      reference ? const Color(0xFFF2F3F6) : const Color(0xFF164E8B),
      BlendMode.src,
    );
    final grid = Paint()
      ..color = reference ? const Color(0xFFD1D5DD) : const Color(0xFF20588F)
      ..strokeWidth = 0.6;
    for (var x = 0.0; x < size.width; x += 20) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = 0.0; y < size.height; y += 20) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (reference) {
      final center = origin + surfaceSize.center(Offset.zero);
      for (final dx in [-220.0, 0.0, 220.0]) {
        _paintText(
          canvas,
          'Hello',
          center + Offset(dx + shift, 0),
          fontFamily: referenceFont!,
          fontSize: 46,
          centered: true,
        );
      }
    } else {
      canvas.drawRect(
        _markerRect.shift(origin + Offset(shift, 0)),
        Paint()..color = const Color(0xFFE02028),
      );
      canvas.drawRect(
        const Rect.fromLTWH(28, 14, 24, 32).shift(origin),
        Paint()..color = const Color(0xFFF2C840),
      );
    }
  }

  @override
  bool shouldRepaint(_ScenePainter oldDelegate) =>
      oldDelegate.origin != origin ||
      oldDelegate.surfaceSize != surfaceSize ||
      oldDelegate.shift != shift ||
      oldDelegate.referenceFont != referenceFont;
}

class _Pixels {
  const _Pixels(this.bytes, this.width, this.height, this.pixelRatio);

  final ByteData bytes;
  final int width;
  final int height;
  final double pixelRatio;

  double _redExcess(int x, int y) {
    final offset = (y * width + x) * 4;
    return bytes.getUint8(offset) -
        (bytes.getUint8(offset + 1) + bytes.getUint8(offset + 2)) / 2;
  }

  // Relative contrast survives the actual translucent wash and its pressure
  // change. Measuring exact red pixels would confuse tint with optical size.
  ({Rect span, double leftTransition}) markerProfile({
    required Rect bounds,
    required double y,
  }) {
    final row = (y * pixelRatio).floor();
    final start = (bounds.left * pixelRatio).ceil();
    final end = (bounds.right * pixelRatio).floor();
    final values = [for (var x = start; x < end; x++) _redExcess(x, row)];
    final edgeCount = (6 * pixelRatio).ceil();
    var floor = 0.0;
    for (var i = 0; i < edgeCount; i++) {
      floor += values[i] + values[values.length - 1 - i];
    }
    floor /= 2 * edgeCount;
    final peak = values.reduce(math.max);
    expect(peak - floor, greaterThan(70), reason: 'Live marker is visible.');

    double crossing(double fraction, {required bool fromLeft}) {
      final level = floor + (peak - floor) * fraction;
      if (fromLeft) {
        for (var i = 1; i < values.length; i++) {
          if (values[i - 1] < level && values[i] >= level) {
            final t = (level - values[i - 1]) / (values[i] - values[i - 1]);
            return (start + i - 0.5 + t) / pixelRatio;
          }
        }
      } else {
        for (var i = values.length - 2; i >= 0; i--) {
          if (values[i] >= level && values[i + 1] < level) {
            final t = (values[i] - level) / (values[i] - values[i + 1]);
            return (start + i + 0.5 + t) / pixelRatio;
          }
        }
      }
      fail('The live marker must have two measurable contrast edges.');
    }

    return (
      span: Rect.fromLTRB(
        crossing(0.5, fromLeft: true),
        y,
        crossing(0.5, fromLeft: false),
        y + 1 / pixelRatio,
      ),
      leftTransition:
          crossing(0.9, fromLeft: true) - crossing(0.1, fromLeft: true),
    );
  }

  Rect foregroundSpan({required Rect bounds, required double y}) {
    final row = (y * pixelRatio).floor();
    int? first;
    int? last;
    for (
      var x = (bounds.left * pixelRatio).ceil();
      x < (bounds.right * pixelRatio).floor();
      x++
    ) {
      final offset = (row * width + x) * 4;
      if (bytes.getUint8(offset) == 0x28 &&
          bytes.getUint8(offset + 1) == 0xD8 &&
          bytes.getUint8(offset + 2) == 0x60 &&
          bytes.getUint8(offset + 3) == 0xFF) {
        first ??= x;
        last = x;
      }
    }
    expect(first, isNotNull, reason: 'The sharp foreground stays visible.');
    return Rect.fromLTRB(
      first! / pixelRatio,
      y,
      (last! + 1) / pixelRatio,
      y + 1 / pixelRatio,
    );
  }

  int changedPixels(_Pixels other, {Rect? excluding}) {
    expect(other.width, width);
    expect(other.height, height);
    expect(other.pixelRatio, pixelRatio);
    var count = 0;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (excluding?.contains(
              Offset((x + 0.5) / pixelRatio, (y + 0.5) / pixelRatio),
            ) ??
            false) {
          continue;
        }
        final offset = (y * width + x) * 4;
        for (var channel = 0; channel < 4; channel++) {
          if ((bytes.getUint8(offset + channel) -
                      other.bytes.getUint8(offset + channel))
                  .abs() >
              1) {
            count++;
            break;
          }
        }
      }
    }
    return count;
  }
}

Future<ui.Image> _captureImage(WidgetTester tester, double pixelRatio) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  return (await tester.runAsync(
    () => boundary.toImage(pixelRatio: pixelRatio),
  ))!;
}

Future<_Pixels> _capture(WidgetTester tester, double pixelRatio) async {
  final image = await _captureImage(tester, pixelRatio);
  try {
    final bytes = (await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    ))!;
    return _Pixels(bytes, image.width, image.height, pixelRatio);
  } finally {
    image.dispose();
  }
}

void _prepareView(WidgetTester tester, Size size, double pixelRatio) {
  tester.view.devicePixelRatio = pixelRatio;
  tester.view.physicalSize = size * pixelRatio;
  addTearDown(tester.view.reset);
}

void _paintText(
  Canvas canvas,
  String text,
  Offset position, {
  required String fontFamily,
  required double fontSize,
  bool centered = false,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize,
        fontWeight: FontWeight.w500,
        color: const Color(0xFF202838),
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  painter.paint(
    canvas,
    centered
        ? position - Offset(painter.width / 2, painter.height / 2)
        : position,
  );
  painter.dispose();
}

Future<String?> _loadReferenceFont() async {
  final paths = [
    if (Platform.isWindows)
      '${Platform.environment['WINDIR'] ?? 'C:/Windows'}/Fonts/segoeui.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/System/Library/Fonts/Supplemental/Arial.ttf',
  ];
  for (final path in paths) {
    final font = File(path);
    if (!await font.exists()) continue;
    final bytes = await font.readAsBytes();
    await (FontLoader(
      'ConvexReference',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    return 'ConvexReference';
  }
  return null;
}

Future<void> _saveComparison(
  ui.Image before,
  ui.Image held,
  String fontFamily,
) async {
  const pixelRatio = 2.0;
  const outputSize = Size(1500, 430);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(pixelRatio);
  canvas.drawColor(const Color(0xFFFAFBFD), BlendMode.src);
  _paintText(
    canvas,
    'Before - live background',
    const Offset(24, 24),
    fontFamily: fontFamily,
    fontSize: 23,
  );
  _paintText(
    canvas,
    'Held - 1.28x production lens',
    const Offset(764, 24),
    fontFamily: fontFamily,
    fontSize: 23,
  );
  for (final panel in [(image: before, x: 20.0), (image: held, x: 760.0)]) {
    canvas.drawImageRect(
      panel.image,
      Rect.fromLTWH(
        0,
        0,
        panel.image.width.toDouble(),
        panel.image.height.toDouble(),
      ),
      Rect.fromLTWH(panel.x, 70, 720, 320),
      Paint()..filterQuality = FilterQuality.high,
    );
  }
  _paintText(
    canvas,
    'Same rendered scene | Clear preset: blur 2 | Skia: affine center and reflected rim; supported Impeller: curved edge',
    const Offset(24, 402),
    fontFamily: fontFamily,
    fontSize: 15,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (outputSize.width * pixelRatio).round(),
    (outputSize.height * pixelRatio).round(),
  );
  try {
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    final directory = Directory('preview');
    await directory.create(recursive: true);
    await File('${directory.path}/liquid-glass-convex-comparison.png')
        .writeAsBytes(
          png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        );
  } finally {
    image.dispose();
    picture.dispose();
  }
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

  for (final scenario in const [
    (
      name: 'light DPR 1',
      brightness: Brightness.light,
      pixelRatio: 1.0,
      origin: Offset(24, 56),
    ),
    (
      name: 'light DPR 2 nested offset',
      brightness: Brightness.light,
      pixelRatio: 2.0,
      origin: Offset(100, 136),
    ),
    (
      name: 'dark DPR 2 nested offset',
      brightness: Brightness.dark,
      pixelRatio: 2.0,
      origin: Offset(100, 136),
    ),
  ]) {
    testWidgets(
      'complete convex surface enlarges and follows live scene at ${scenario.name}',
      (tester) async {
        _prepareView(tester, _viewSize, scenario.pixelRatio);
        final backgroundShift = ValueNotifier(0.0);
        addTearDown(backgroundShift.dispose);
        await tester.pumpWidget(
          _SurfaceHarness(
            origin: scenario.origin,
            backgroundShift: backgroundShift,
            brightness: scenario.brightness,
          ),
        );
        await tester.pumpAndSettle();
        final surface = find.byKey(_surfaceKey);
        final retainedSurfaceState = tester.state(surface);
        expect(
          find.descendant(of: surface, matching: find.byType(BackdropFilter)),
          findsOneWidget,
          reason: 'The production nonzero blur remains in the composition.',
        );
        expect(find.byKey(_lensKey), findsNothing);

        final before = await _capture(tester, scenario.pixelRatio);
        final bounds = scenario.origin & _surfaceSize;
        // Both endpoint windows stay in blue scene even after the marker moves.
        final markerBounds = (const Rect.fromLTWH(
          96,
          0,
          144,
          60,
        )).shift(scenario.origin);
        final markerY = scenario.origin.dy + 18;
        final foregroundY = scenario.origin.dy + 30;
        final markerBefore = before.markerProfile(
          bounds: markerBounds,
          y: markerY,
        );
        expect(
          markerBefore.leftTransition,
          greaterThan(8),
          reason: 'A real softened scene, not only a tinted sharp rectangle.',
        );
        final foregroundBefore = before.foregroundSpan(
          bounds: bounds,
          y: foregroundY,
        );
        expect(foregroundBefore.width, closeTo(_foregroundRect.width, 0.01));

        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(_pointerKey)),
        );
        try {
          await tester.pumpAndSettle();
          expect(find.byKey(_lensKey), findsOneWidget);
          final retainedLens = tester.element(find.byKey(_lensKey));
          final lensBounds = tester
              .getRect(find.byKey(_lensKey))
              .shift(-tester.getTopLeft(find.byKey(_captureKey)));
          final held = await _capture(tester, scenario.pixelRatio);
          final markerHeld = held.markerProfile(
            bounds: markerBounds,
            y: markerY,
          );
          expect(
            markerHeld.span.width / markerBefore.span.width,
            inInclusiveRange(1.22, 1.34),
            reason: 'Background edges must show the stronger 1.28x center.',
          );
          expect(
            held.foregroundSpan(bounds: bounds, y: foregroundY),
            foregroundBefore,
            reason: 'The sharp foreground must not enter backdrop refraction.',
          );
          expect(
            before.changedPixels(held, excluding: lensBounds.inflate(2)),
            0,
            reason:
                'Pressure optics must remain within their capsule footprint.',
          );

          backgroundShift.value = _sceneShift;
          await tester.pump();
          expect(tester.state(surface), same(retainedSurfaceState));
          expect(tester.element(find.byKey(_lensKey)), same(retainedLens));
          final moved = await _capture(tester, scenario.pixelRatio);
          final markerMoved = moved.markerProfile(
            bounds: markerBounds,
            y: markerY,
          );
          expect(
            markerMoved.span.center.dx - markerHeld.span.center.dx,
            closeTo(_sceneShift * 1.28, 1.5),
            reason: 'The same held lens must sample the newly repainted scene.',
          );
          expect(
            markerMoved.span.width / markerBefore.span.width,
            inInclusiveRange(1.22, 1.34),
          );
          expect(
            moved.foregroundSpan(bounds: bounds, y: foregroundY),
            foregroundBefore,
          );

          backgroundShift.value = 0;
          await tester.pump();
          final restoredHeld = await _capture(tester, scenario.pixelRatio);
          expect(
            held.changedPixels(restoredHeld),
            0,
            reason: 'Repainting the old scene cannot leave a stale snapshot.',
          );
        } finally {
          await gesture.up();
          await tester.pumpAndSettle();
        }
        expect(find.byKey(_lensKey), findsNothing);
        final released = await _capture(tester, scenario.pixelRatio);
        expect(
          before.changedPixels(released),
          0,
          reason:
              'Release must restore the complete resting material and scene.',
        );
        expect(tester.takeException(), isNull);
      },
      skip: kIsWeb,
    );
  }

  testWidgets(
    'capture legible real-background before and held lens comparison',
    (tester) async {
      _prepareView(tester, _referenceViewSize, 2);
      final fontFamily = await tester.runAsync(_loadReferenceFont);
      expect(
        fontFamily,
        isNotNull,
        reason:
            'Reference capture needs a real font, not the test Ahem blocks.',
      );
      final backgroundShift = ValueNotifier(0.0);
      addTearDown(backgroundShift.dispose);
      await tester.pumpWidget(
        _SurfaceHarness(
          origin: const Offset(60, 112),
          backgroundShift: backgroundShift,
          referenceFont: fontFamily,
        ),
      );
      await tester.pumpAndSettle();
      final before = await _captureImage(tester, 2);
      ui.Image? held;
      try {
        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(_pointerKey)),
        );
        try {
          await tester.pumpAndSettle();
          held = await _captureImage(tester, 2);
          await tester.runAsync(
            () => _saveComparison(before, held!, fontFamily!),
          );
        } finally {
          await gesture.up();
          await tester.pumpAndSettle();
        }
      } finally {
        before.dispose();
        held?.dispose();
      }
      expect(tester.takeException(), isNull);
    },
    skip:
        kIsWeb || !const bool.fromEnvironment('CAPTURE_LIQUID_GLASS_REFERENCE'),
  );
}
