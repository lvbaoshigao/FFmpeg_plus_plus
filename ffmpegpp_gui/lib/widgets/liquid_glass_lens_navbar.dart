import 'package:flutter/widgets.dart';

/// Shared policy for the app's hosted liquid-lens navigation.
///
/// The indicator preference alone must never turn a theme/gray/blur navigation
/// surface into a liquid-glass bar. Both the bottom tab bar and the side rail
/// use this policy so accessibility fallbacks and the nav surface stay aligned.
final class LiquidGlassLensNavBar {
  const LiquidGlassLensNavBar._();

  /// Whether the hosted third-party lens interaction is allowed.
  ///
  /// `navStyle` is deliberately required: a stale `selectionIndicatorStyle`
  /// must not enable a liquid shell after the user selects theme, gray, or blur.
  static bool enabledOf(
    BuildContext context, {
    required bool optIn,
    required String navStyle,
    required String indicatorStyle,
  }) {
    if (!optIn || navStyle != 'liquid' || indicatorStyle != 'liquid') return false;
    final media = MediaQuery.of(context);
    return media.textScaler.scale(10.5) <= 12 &&
        !media.disableAnimations &&
        !media.highContrast;
  }

  /// Resolves a static selection material when the shell is not liquid.
  ///
  /// This keeps a stale `liquid` indicator preference from selecting a liquid
  /// paint path in the theme/gray/blur rail while retaining explicit blur and
  /// outline choices.
  static String selectionStyleOf({
    required bool optIn,
    required String navStyle,
    required String indicatorStyle,
  }) {
    if ((!optIn || navStyle != 'liquid') && indicatorStyle == 'liquid') {
      return 'theme';
    }
    return indicatorStyle;
  }
}
