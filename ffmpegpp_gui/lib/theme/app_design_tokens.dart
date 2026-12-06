import 'package:material_ui/material_ui.dart';

/// Shared, role-based foundations for FFmpeg++'s quiet content layer.
///
/// Glass belongs to floating navigation, tools and overlays. Content uses these
/// opaque surfaces independently of the user's accent / Android Monet seed.
/// Explicit theme-colored and neutral-gray appearance choices remain separate.
abstract final class AppDesignTokens {
  static const double spacing4 = 4;
  static const double spacing8 = 8;
  static const double spacing12 = 12;
  static const double spacing16 = 16;
  static const double spacing24 = 24;
  static const double spacing32 = 32;

  static const double cardRadius = 26;
  static const double controlRadius = 12;
  static const double minimumTouchTarget = 44;
  static const double minimumPointerTarget = 28;

  static Color page(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFF17171A)
      : const Color(0xFFF2F2F7);

  static Color content(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFF242428)
      : const Color(0xFFFFFFFF);

  static Color contentHigh(Brightness brightness) =>
      brightness == Brightness.dark
      ? const Color(0xFF303035)
      : const Color(0xFFF7F7FA);

  static Color input(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFF303035)
      : const Color(0xFFEDEDF2);

  static Color primaryText(Brightness brightness) =>
      brightness == Brightness.dark
      ? const Color(0xFFF5F5F7)
      : const Color(0xFF1C1C1E);

  // Both roles exceed WCAG AA (4.5:1) on every content/input/page surface.
  // Use the full color, not an opacity multiplier that depends on the wallpaper.
  static Color secondaryText(Brightness brightness) =>
      brightness == Brightness.dark
      ? const Color(0xFFC5C5CE)
      : const Color(0xFF5C5C66);

  static Color separator(Brightness brightness, {bool highContrast = false}) {
    if (highContrast) {
      return brightness == Brightness.dark
          ? const Color(0xFF8E8E98)
          : const Color(0xFF767680);
    }
    return brightness == Brightness.dark
        ? const Color(0xFF4A4A52)
        : const Color(0xFFD1D1D6);
  }

  /// Replaces content roles only; accent, semantic/status and Monet colors stay.
  static ColorScheme applySurfaces(ColorScheme scheme) {
    final brightness = scheme.brightness;
    return scheme.copyWith(
      surface: page(brightness),
      surfaceDim: page(brightness),
      surfaceBright: contentHigh(brightness),
      surfaceContainerLowest: page(brightness),
      surfaceContainerLow: content(brightness),
      surfaceContainer: content(brightness),
      surfaceContainerHigh: contentHigh(brightness),
      surfaceContainerHighest: input(brightness),
      onSurface: primaryText(brightness),
      onSurfaceVariant: secondaryText(brightness),
      outline: separator(brightness, highContrast: true),
      outlineVariant: separator(brightness),
    );
  }
}
