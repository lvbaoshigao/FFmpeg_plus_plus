import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../theme/app_design_tokens.dart';

/// A node face over the canvas's shared material. Only a color wash and border
/// are needed here: a filter or refractive layer per node would multiply the
/// cost of panning a large graph and blur the canvas a second time.
class NodeCanvasSurface extends StatelessWidget {
  const NodeCanvasSurface({
    super.key,
    required this.defaultColor,
    required this.child,
    this.customColor,
    this.selected = false,
    this.width,
    this.height,
    this.radius = 10,
    this.padding = EdgeInsets.zero,
  });

  final Color defaultColor;

  /// User color or a plugin's declared display color. An explicit color keeps
  /// the established 180/255 wash instead of being replaced by clear glass.
  final int? customColor;
  final Widget child;
  final bool selected;
  final double? width;
  final double? height;
  final double radius;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (material, opacity) = context
        .select<AppState, (CardMaterial, double)>(
          (state) => (state.config.cardMaterial, state.config.cardOpacity),
        );
    final opaqueFallback =
        MediaQuery.highContrastOf(context) ||
        glass.GlassAccessibilityData.of(context).reduceTransparency;
    final translucent = material != CardMaterial.solid && !opaqueFallback;
    final op = opacity.isFinite ? opacity.clamp(0.0, 1.0) : 1.0;
    final clear = material == CardMaterial.transparentLiquidGlass;
    final Color fill;
    if (customColor != null) {
      // Color customization is independent of the application material.
      fill = Color(customColor!).withAlpha(opaqueFallback ? 255 : 180);
    } else if (!translucent) {
      fill = opaqueFallback
          ? AppDesignTokens.content(scheme.brightness)
          : defaultColor.withAlpha(255);
    } else {
      final base = clear
          ? (scheme.brightness == Brightness.dark
                ? const Color(0xFFF2F5FF)
                : Colors.white)
          : Color.lerp(
              AppDesignTokens.content(scheme.brightness),
              defaultColor.withAlpha(255),
              0.35,
            )!;
      final alpha = switch (material) {
        CardMaterial.transparentLiquidGlass => (18 * op).round().clamp(3, 22),
        CardMaterial.liquidGlass => (100 * op).round().clamp(44, 176),
        CardMaterial.frosted => (142 * op).round().clamp(108, 196),
        CardMaterial.solid => 255,
      };
      fill = base.withAlpha(alpha);
    }
    return Container(
      width: width,
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: selected
              ? scheme.primary
              : opaqueFallback
              ? AppDesignTokens.separator(scheme.brightness, highContrast: true)
              : translucent
              ? scheme.onSurface.withAlpha(clear ? 72 : 56)
              : scheme.outlineVariant.withAlpha(100),
          width: selected ? 2 : 1,
        ),
        boxShadow: translucent
            ? null
            : [
                BoxShadow(
                  color: scheme.shadow.withAlpha(30),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: DefaultTextStyle.merge(
        // Protect the glyphs locally instead of making the whole face opaque
        // for the brightest possible wallpaper. Explicit accessibility requests
        // still use the solid fallback above.
        style: TextStyle(
          shadows: translucent
              ? [
                  Shadow(
                    color: scheme.brightness == Brightness.dark
                        ? const Color(0xB3000000)
                        : const Color(0xCCFFFFFF),
                    blurRadius: 3,
                    offset: const Offset(0, 0.5),
                  ),
                ]
              : const [],
        ),
        child: child,
      ),
    );
  }
}
