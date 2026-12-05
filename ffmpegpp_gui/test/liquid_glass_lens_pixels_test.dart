import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_nav_motion.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _captureKey = ValueKey('lens-pixel-capture');
const _surfaceKey = ValueKey('lens-pixel-surface');
const _viewSize = Size(480, 320);
const _surfaceSize = Size(312, 60);
const _contentInsets = EdgeInsets.symmetric(horizontal: 6, vertical: 4);
const _background = Color(0xFF164E8B);
const _markerColor = Color(0xFFE02028);
const _foregroundColor = Color(0xFF28D860);
const _controlColor = Color(0xFFF2C840);
const _markerRect = Rect.fromLTWH(144, 18, 48, 24);
const _foregroundRect = Rect.fromLTWH(152, 24, 8, 12);
const _controlRect = Rect.fromLTWH(28, 22, 24, 16);

// Exercise the production optical layer independently of tab selection, tint,
// reflections, and blur. Otherwise changing decoration could produce a passing
// pixel difference even if the actual scene were never magnified.
class _LensHarness extends StatefulWidget {
  const _LensHarness({required this.origin});

  final Offset origin;

  @override
  State<_LensHarness> createState() => _LensHarnessState();
}

class _LensHarnessState extends State<_LensHarness>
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
  Widget build(BuildContext context) => MaterialApp(
    theme: AppTheme.light(glassEffect: 'none'),
    home: Align(
      alignment: Alignment.topLeft,
      child: RepaintBoundary(
        key: _captureKey,
        child: SizedBox.fromSize(
          size: _viewSize,
          child: Stack(
            children: [
              const Positioned.fill(child: ColoredBox(color: _background)),
              Positioned.fromRect(
                rect: _markerRect.shift(widget.origin),
                child: const ColoredBox(color: _markerColor),
              ),
              Positioned.fromRect(
                rect: _controlRect.shift(widget.origin),
                child: const ColoredBox(color: _controlColor),
              ),
              Positioned(
                left: widget.origin.dx,
                top: widget.origin.dy,
                width: _surfaceSize.width,
                height: _surfaceSize.height,
                child: Listener(
                  key: _surfaceKey,
                  behavior: HitTestBehavior.opaque,
                  // The hold is at the selected middle slot and vertical center,
                  // so only pressure changes; selection cannot move the marker.
                  onPointerDown: (event) =>
                      _motion.press(event.pointer, 1, 0.5),
                  onPointerUp: (event) => _motion.release(event.pointer),
                  onPointerCancel: (event) => _motion.release(event.pointer),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(30),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        IgnorePointer(
                          child: GlassNavLens(
                            motion: _motion,
                            itemCount: 3,
                            contentInsets: _contentInsets,
                            rtl: false,
                          ),
                        ),
                        // A foreground reference crosses the magnified marker.
                        // Like the real nav icons, it paints after the lens.
                        Positioned.fromRect(
                          rect: _foregroundRect,
                          child: const ColoredBox(color: _foregroundColor),
                        ),
                      ],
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

class _Pixels {
  const _Pixels(this.bytes, this.width, this.height, this.pixelRatio);

  final ByteData bytes;
  final int width;
  final int height;
  final double pixelRatio;

  Rect horizontalSpan(Color color, {required double y, required Rect bounds}) {
    final argb = color.toARGB32();
    final red = (argb >> 16) & 0xff;
    final green = (argb >> 8) & 0xff;
    final blue = argb & 0xff;
    final row = (y * pixelRatio).floor();
    int? first;
    int? last;
    for (
      var x = (bounds.left * pixelRatio).ceil();
      x < (bounds.right * pixelRatio).floor();
      x++
    ) {
      final offset = (row * width + x) * 4;
      // Include solid marker pixels while tolerating interpolation at its edge.
      if ((bytes.getUint8(offset) - red).abs() <= 24 &&
          (bytes.getUint8(offset + 1) - green).abs() <= 24 &&
          (bytes.getUint8(offset + 2) - blue).abs() <= 24 &&
          bytes.getUint8(offset + 3) >= 250) {
        first ??= x;
        last = x;
      }
    }
    expect(first, isNotNull, reason: 'The reference marker must be visible.');
    return Rect.fromLTRB(
      first! / pixelRatio,
      row / pixelRatio,
      (last! + 1) / pixelRatio,
      (row + 1) / pixelRatio,
    );
  }

  int changedPixels(_Pixels other, {Rect? excluding}) {
    expect(other.width, width);
    expect(other.height, height);
    expect(other.pixelRatio, pixelRatio);
    var changed = 0;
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
            changed++;
            break;
          }
        }
      }
    }
    return changed;
  }
}

Future<_Pixels> _capture(WidgetTester tester, double pixelRatio) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      return _Pixels(
        (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!,
        image.width,
        image.height,
        pixelRatio,
      );
    } finally {
      image.dispose();
    }
  }))!;
}

void main() {
  for (final scenario in const [
    (name: 'DPR 1', pixelRatio: 1.0, origin: Offset(24, 48)),
    (name: 'DPR 1 nested offset', pixelRatio: 1.0, origin: Offset(92, 132)),
    (name: 'DPR 2 nested offset', pixelRatio: 2.0, origin: Offset(92, 132)),
  ]) {
    testWidgets(
      'held lens enlarges live backdrop without moving foreground at ${scenario.name}',
      (tester) async {
        tester.view.devicePixelRatio = scenario.pixelRatio;
        tester.view.physicalSize = _viewSize * scenario.pixelRatio;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(_LensHarness(origin: scenario.origin));
        await tester.pumpAndSettle();

        expect(find.byType(RawMagnifier), findsNothing);
        final before = await _capture(tester, scenario.pixelRatio);
        final bounds = scenario.origin & _surfaceSize;
        final row = scenario.origin.dy + _surfaceSize.height / 2;
        final markerBefore = before.horizontalSpan(
          _markerColor,
          y: row,
          bounds: bounds,
        );
        final foregroundBefore = before.horizontalSpan(
          _foregroundColor,
          y: row,
          bounds: bounds,
        );
        expect(markerBefore.width, closeTo(_markerRect.width, 0.1));
        expect(foregroundBefore.width, closeTo(_foregroundRect.width, 0.1));

        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(_surfaceKey)),
        );
        await tester.pumpAndSettle();
        expect(find.byType(RawMagnifier), findsOneWidget);
        final lensBounds = tester
            .getRect(find.byType(RawMagnifier))
            .shift(-tester.getTopLeft(find.byKey(_captureKey)));
        final held = await _capture(tester, scenario.pixelRatio);
        final markerHeld = held.horizontalSpan(
          _markerColor,
          y: row,
          bounds: bounds,
        );

        // The asymmetric marker must enlarge and move away from the finger.
        // A tint/highlight, blur, or foreground-only transform cannot pass this.
        expect(markerHeld.width, greaterThan(markerBefore.width * 1.22));
        expect(markerHeld.width, lessThan(markerBefore.width * 1.36));
        expect(markerHeld.right, greaterThan(markerBefore.right + 0.75));
        expect(
          markerHeld.center.dx,
          greaterThan(markerBefore.center.dx + 0.25),
        );
        expect(
          held.horizontalSpan(_foregroundColor, y: row, bounds: bounds),
          foregroundBefore,
          reason: 'Content above the lens must retain its position and width.',
        );
        expect(
          before.changedPixels(held, excluding: lensBounds.inflate(1)),
          0,
          reason:
              'The backdrop outside the pressure footprint must stay fixed.',
        );

        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byType(RawMagnifier), findsNothing);
        final released = await _capture(tester, scenario.pixelRatio);
        expect(
          before.changedPixels(released),
          0,
          reason: 'Releasing the lens must restore the unmagnified live scene.',
        );
        expect(tester.takeException(), isNull);
      },
      skip: kIsWeb,
    );
  }
}
