import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassAccessibilityData;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import 'desktop_resize_scope.dart';
import 'liquid_glass_fallback.dart';

/// A decorative selection surface that fills its parent's finite bounds.
///
/// The navigation item owns its input, focus, and selected semantics. Glass
/// styles use neutral tints independently of the application's accent color.
final class SelectionHighlight extends StatelessWidget {
  /// Uses the configured selection style unless [style] overrides it.
  const SelectionHighlight({super.key, this.radius = 12, this.style});

  /// The corner radius in logical pixels.
  final double radius;

  /// Optional theme, liquid, blur, or outline override for a local preview.
  final String? style;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final configured =
        style ??
        context.select<AppState?, String>(
          (state) => state?.config.selectionIndicatorStyle ?? 'theme',
        );
    final resolved = switch (configured) {
      'liquid' || 'blur' || 'outline' => configured,
      _ => 'theme',
    };
    final corners = BorderRadius.circular(radius);
    final accessibility = GlassAccessibilityData.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final opaque = highContrast || accessibility.reduceTransparency;
    final neutralInk = neutralGray(scheme.onSurface);

    Widget surface;
    if (opaque) {
      surface = DecoratedBox(
        decoration: BoxDecoration(
          color: neutralGray(scheme.surfaceContainerHighest),
          borderRadius: corners,
          border: Border.all(color: scheme.onSurface, width: 2),
        ),
        child: const SizedBox.expand(),
      );
    } else if (resolved == 'theme' || resolved == 'outline') {
      surface = DecoratedBox(
        decoration: BoxDecoration(
          color: resolved == 'theme'
              ? neutralInk.withValues(alpha: 0.09)
              : null,
          borderRadius: corners,
          border: resolved == 'outline'
              ? Border.all(color: neutralInk.withValues(alpha: 0.42), width: 1)
              : null,
        ),
        child: const SizedBox.expand(),
      );
    } else {
      final tuning = glassTuningOf(context);
      final opacity = context
          .select<AppState?, double>(
            (state) => state?.config.cardOpacity ?? 0.7,
          )
          .clamp(0.0, 1.0);
      final isDark = scheme.brightness == Brightness.dark;
      final alpha = ((isDark ? 0.22 : 0.28) * opacity * tuning.tintScale).clamp(
        0.0,
        0.50,
      );
      final body = DecoratedBox(
        decoration: BoxDecoration(
          color: neutralGray(scheme.surfaceContainerHighest)
              .withValues(alpha: alpha),
          borderRadius: corners,
          // Selection remains visible even with all glass edge effects disabled.
          border: Border.all(
            color: neutralInk.withValues(alpha: isDark ? 0.20 : 0.16),
            width: 0.65,
          ),
        ),
        child: const SizedBox.expand(),
      );
      final resizing = DesktopResizeScope.isResizingOf(context);
      final effectsReduced =
          MediaQuery.disableAnimationsOf(context) ||
          accessibility.reduceMotion ||
          (isMobilePlatform && mobileGlassEffectsReducedOf(context));
      final sigma = isMobilePlatform
          ? mobileGlassSigma(tunedGlassSigma(8, tuning))
          : tunedGlassSigma(8, tuning);
      if (effectsReduced || resizing || sigma <= 0) {
        // A static surface is simpler than keeping a disabled backdrop node in
        // the tree; this also avoids unnecessary save-layer setup on mobile.
        surface = body;
      } else if (resolved == 'liquid' && isMobilePlatform) {
        surface = MobileGlassSelection(radius: radius, style: resolved);
      } else if (resolved == 'liquid') {
        surface = LiquidGlassBackdrop(
          borderRadius: corners,
          sigma: sigma,
          tuning: tuning,
          opacity: opacity,
          child: body,
        );
      } else {
        surface = ClipRRect(
          borderRadius: corners,
          child: BackdropFilter(filter: cachedGlassBlur(sigma), child: body),
        );
      }
    }

    return IgnorePointer(child: ExcludeSemantics(child: surface));
  }
}
