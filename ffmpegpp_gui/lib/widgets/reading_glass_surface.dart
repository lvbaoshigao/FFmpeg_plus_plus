import 'dart:math' as math;

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';

import '../theme/app_design_tokens.dart';

/// A single directional optical contour, matching the pill's delicate edge.
/// Reflections stay on the rim, leaving the smoked body free of gray sheen.
class _LiquidSurfaceRim extends CustomPainter {
  const _LiquidSurfaceRim({
    required this.radius,
    required this.strength,
    required this.lightAngle,
  });
  final double radius;
  final double strength;
  final double lightAngle;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.shortestSide < 8) return;
    final rect = Offset.zero & size;
    final contour = RRect.fromRectAndRadius(
      rect.deflate(0.4),
      Radius.circular(radius),
    );
    final light = Alignment(math.cos(lightAngle), math.sin(lightAngle));
    final shader = LinearGradient(
      begin: light,
      end: Alignment(-light.x, -light.y),
      colors: [
        Colors.white.withValues(alpha: (0.40 * strength).clamp(0.0, 1.0)),
        Colors.white.withValues(alpha: (0.047 * strength).clamp(0.0, 1.0)),
        Colors.transparent,
        Colors.white.withValues(alpha: (0.188 * strength).clamp(0.0, 1.0)),
      ],
      stops: const [0, 0.24, 0.63, 1],
    ).createShader(rect);
    canvas.drawRRect(
      contour,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..shader = shader,
    );
    shader.dispose();
  }

  @override
  bool shouldRepaint(_LiquidSurfaceRim old) =>
      old.radius != radius ||
      old.strength != strength ||
      old.lightAngle != lightAngle;
}

/// The native-independent liquid surface shared by panels and widget previews.
/// Configuration and platform capability selection belong to the caller.
class ReadingGlassSurface extends StatelessWidget {
  const ReadingGlassSurface({
    super.key,
    required this.settings,
    required this.child,
    this.radius = AppDesignTokens.cardRadius,
    this.padding = EdgeInsets.zero,
    this.quality = glass.GlassQuality.premium,
    this.highlight = 1,
  });

  final glass.LiquidGlassSettings settings;
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final glass.GlassQuality quality;

  /// Optical reflections follow the same highlight preference as the pills.
  final double highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accessibility = glass.GlassAccessibilityData.of(context);
    final opaque =
        MediaQuery.highContrastOf(context) || accessibility.reduceTransparency;
    final readingTint = AppDesignTokens.liquidGlassBase(
      scheme,
      settings.glassColor,
    );
    // Floating tools share AppCard's local text protection. Requiring every
    // pixel to contrast with both black and white made the entire toolbar an
    // opaque black strip even when Liquid Glass was selected.
    final alpha = (settings.glassColor.a * 255).round().clamp(24, 122);
    final shine = highlight.isFinite ? highlight.clamp(0.0, 1.6) : 0.0;
    final edge = settings.rimLight.isFinite
        ? settings.rimLight.clamp(0.0, 2.0)
        : 0.0;
    final rimStrength = shine * edge;
    return glass.GlassContainer.card(
      surfaceStyle: opaque
          ? glass.GlassSurfaceStyle.solid
          : glass.GlassSurfaceStyle.glass,
      shape: glass.LiquidRoundedSuperellipse(borderRadius: radius),
      padding: EdgeInsets.zero,
      useOwnLayer: true,
      // The reading wash owns density. Do not stack native frost, gray tint,
      // thick rim shading and a second film into a metallic-looking slab.
      settings: opaque
          ? null
          : settings.copyWith(
              glassColor: Colors.transparent,
              bodyMode: glass.GlassBodyMode.clear,
              // Zero opacity alone leaves a sigma floor in Standard/Skia.
              frost: 0,
              frostOpacity: 0,
              thickness: 10,
              edgeAbsorption: 0,
              rimShade: 0,
              rimShadeEnds: 0,
              bodyShade: 0,
              lightIntensity: 0.08 * rimStrength,
              fresnelStrength: 0.2 * rimStrength,
              rimLight: 0.55 * rimStrength,
              shadow: const [],
            ),
      quality: opaque ? null : quality,
      color: opaque ? AppDesignTokens.content(scheme.brightness) : null,
      clipBehavior: Clip.antiAlias,
      // GlassContainer.color is ignored for glass. The reading film must be
      // painted over the whole clipped surface, including its padding. Keeping
      // padding outside this film produces a rectangular stripe behind labels.
      child: CustomPaint(
        foregroundPainter: opaque || rimStrength <= 0
            ? null
            : _LiquidSurfaceRim(
                radius: radius,
                strength: rimStrength,
                lightAngle: settings.lightAngle - math.pi,
              ),
        child: ColoredBox(
          color: opaque ? Colors.transparent : readingTint.withAlpha(alpha),
          child: DefaultTextStyle.merge(
            style: TextStyle(
              shadows: opaque
                  ? const []
                  : [
                      Shadow(
                        color: scheme.brightness == Brightness.dark
                            ? const Color(0xB3000000)
                            : const Color(0xCCFFFFFF),
                        blurRadius: 3,
                        offset: const Offset(0, 0.5),
                      ),
                    ],
            ),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}
