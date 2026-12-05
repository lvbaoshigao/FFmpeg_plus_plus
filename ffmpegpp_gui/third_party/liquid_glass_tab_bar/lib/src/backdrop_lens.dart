import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart' as lgr;

/// Shared live optics for the app adapter and the hosted droplet.
///
/// The clear center magnifies the real backdrop by up to 1.28x. Impeller adds
/// curved edge displacement and chromatic separation through the existing
/// renderer. Skia keeps one seamless affine filter; its colored rim is painted
/// reflection, not scene-dependent dispersion.
class GlassBackdropLens extends StatelessWidget {
  const GlassBackdropLens({
    super.key,
    required this.size,
    required this.focus,
    required this.activation,
    this.magnifierKey,
  });

  final Size size;
  final Offset focus;
  final double activation;
  final Key? magnifierKey;

  static double magnificationOf(double activation) =>
      1 + 0.28 * activation.clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final pressure = activation.clamp(0.0, 1.0);
    final scale = magnificationOf(pressure);
    final radius = size.height / 2;
    final mobile =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final shaderEdge = mobile && ui.ImageFilter.isShaderFilterSupported;
    final lens = RawMagnifier(
      key: magnifierKey,
      size: size,
      magnificationScale: scale,
      focalPointOffset: (focus - size.center(Offset.zero)) * (1 - 1 / scale),
      decoration: MagnifierDecoration(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
    );
    return SizedBox.fromSize(
      size: size,
      child: CustomPaint(
        foregroundPainter: _ConvexLensRim(pressure),
        child: Stack(
          fit: StackFit.expand,
          children: [
            lens,
            if (shaderEdge && pressure > 0.0005)
              lgr.LiquidGlass.withOwnLayer(
                shape: const lgr.LiquidRoundedSuperellipse(borderRadius: 999),
                settings: lgr.LiquidGlassSettings(
                  // Bound refraction below half the aperture height; a broad
                  // band can fold tiny capsules. Thickness uses physical pixels.
                  thickness:
                      math.min(size.shortestSide * 0.06, 3.0) *
                      MediaQuery.devicePixelRatioOf(context) *
                      pressure,
                  refractiveIndex: 1 + 0.30 * pressure,
                  chromaticAberration: 0.018 * pressure,
                  glassColor: const Color(0x00FFFFFF),
                  blur: 0,
                  saturation: 1,
                  lightIntensity: 0.20 * pressure,
                  ambientStrength: 0,
                ),
                child: const SizedBox.expand(),
              ),
          ],
        ),
      ),
    );
  }
}

class _ConvexLensRim extends CustomPainter {
  const _ConvexLensRim(this.pressure);

  final double pressure;

  @override
  void paint(Canvas canvas, Size size) {
    if (pressure <= 0 || size.isEmpty) return;
    final bounds = (Offset.zero & size).deflate(0.7);
    final shape = RRect.fromRectAndRadius(
      bounds,
      Radius.circular(bounds.height / 2),
    );
    // A thin cool/warm reflection gives the transparent lens a visible lip.
    // No translucent fill is placed over the clear magnified center.
    canvas.drawRRect(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..shader = ui.Gradient.sweep(
          bounds.center,
          [
            const Color(0xFFE7FCFF).withValues(alpha: 0.15 * pressure),
            const Color(0xFF79D9FF).withValues(alpha: 0.23 * pressure),
            const Color(0xFFFFB2D1).withValues(alpha: 0.18 * pressure),
            const Color(0xFFFFFFFF).withValues(alpha: 0.56 * pressure),
            const Color(0xFFD7F5FF).withValues(alpha: 0.27 * pressure),
            const Color(0xFFE7FCFF).withValues(alpha: 0.15 * pressure),
          ],
          [0, 0.20, 0.42, 0.67, 0.83, 1],
        ),
    );
    final inset = shape.deflate(1.7);
    canvas.drawRRect(
      inset,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.65
        ..shader = ui.Gradient.linear(
          bounds.topLeft,
          bounds.bottomRight,
          [
            const Color(0xFFFFFFFF).withValues(alpha: 0.18 * pressure),
            const Color(0x00FFFFFF),
            const Color(0xFFC9E8FF).withValues(alpha: 0.15 * pressure),
          ],
          [0, 0.50, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_ConvexLensRim oldDelegate) =>
      oldDelegate.pressure != pressure;
}
