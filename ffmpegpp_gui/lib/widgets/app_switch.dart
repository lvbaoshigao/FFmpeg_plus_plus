import 'package:material_ui/material_ui.dart';

/// Shared lighting for the existing native [Switch] and [SwitchListTile]s.
///
/// Install in `ThemeData.switchTheme`; retain the native controls so their drag
/// gestures, keyboard actions, focus, semantics and reduced-motion behavior stay
/// with Flutter. This theme creates no animation controllers or semantic nodes,
/// and leaves layout, hit targets and per-control color overrides unchanged.
///
/// Flutter paints [Switch.thumbIcon] directly as a font glyph; it does not build
/// the Icon widget. A circular glyph with two [Shadow]s therefore supplies the
/// raised face and soft highlight without an ineffective CustomPaint subclass.
/// The native track has no painter hook: its inset contour uses a darker fill
/// and a fine inner outline, rather than replacing the switch's render object.
///
/// Also install [AppSwitchThemeAdaptation] in `ThemeData.adaptations` so existing
/// adaptive switches inherit this theme on iOS and macOS as well.
SwitchThemeData appSwitchThemeFor(ColorScheme scheme) {
  final dark = scheme.brightness == Brightness.dark;
  final offTrack = Color.alphaBlend(
    scheme.onSurface.withValues(alpha: dark ? 0.10 : 0.07),
    scheme.surfaceContainerHighest,
  );
  final disabledTrack = Color.alphaBlend(
    scheme.onSurface.withValues(alpha: dark ? 0.06 : 0.04),
    scheme.surfaceContainer,
  );
  final thumbFace = Color.lerp(
    scheme.surface,
    Colors.white,
    dark ? 0.82 : 0.95,
  )!;
  final disabledThumbFace = Color.lerp(thumbFace, disabledTrack, 0.48)!;

  Color faceFor(Set<WidgetState> states) {
    if (states.contains(WidgetState.disabled)) return disabledThumbFace;
    return states.contains(WidgetState.pressed)
        ? Color.lerp(thumbFace, scheme.surfaceContainerHighest, 0.08)!
        : thumbFace;
  }

  return SwitchThemeData(
    trackColor: WidgetStateProperty.resolveWith((states) {
      final selected = states.contains(WidgetState.selected);
      if (states.contains(WidgetState.disabled)) {
        return selected
            ? Color.alphaBlend(
                scheme.primary.withValues(alpha: dark ? 0.24 : 0.22),
                disabledTrack,
              )
            : disabledTrack;
      }
      return selected ? scheme.primary : offTrack;
    }),
    trackOutlineColor: WidgetStateProperty.resolveWith((states) {
      final selected = states.contains(WidgetState.selected);
      if (states.contains(WidgetState.disabled)) {
        return scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.10);
      }
      if (states.contains(WidgetState.focused)) {
        return selected
            ? Color.alphaBlend(
                scheme.onPrimary.withValues(alpha: 0.55),
                scheme.primary,
              )
            : scheme.primary;
      }
      return selected
          ? Color.alphaBlend(
              scheme.shadow.withValues(alpha: dark ? 0.28 : 0.16),
              scheme.primary,
            )
          : scheme.shadow.withValues(alpha: dark ? 0.40 : 0.18);
    }),
    trackOutlineWidth: WidgetStateProperty.resolveWith(
      (states) =>
          states.contains(WidgetState.focused) &&
              !states.contains(WidgetState.disabled)
          ? 1.8
          : 0.9,
    ),
    // A slightly darker rim remains below the light circular face. Returning an
    // icon for both values also keeps Material 3's thumb diameter consistent.
    thumbColor: WidgetStateProperty.resolveWith(
      (states) => Color.alphaBlend(
        scheme.shadow.withValues(alpha: dark ? 0.13 : 0.065),
        faceFor(states),
      ),
    ),
    thumbIcon: WidgetStateProperty.resolveWith((states) {
      final disabled = states.contains(WidgetState.disabled);
      return Icon(
        Icons.circle,
        // The Material Icons circle fills 5/6 of its em square: 28 gives a
        // 23.3px face inside the native Material 3 thumb's 24px diameter.
        size: 28,
        color: faceFor(states),
        shadows: [
          Shadow(
            color: scheme.shadow.withValues(
              alpha: disabled ? (dark ? 0.18 : 0.10) : (dark ? 0.50 : 0.27),
            ),
            offset: const Offset(1.5, 2.0),
            blurRadius: disabled ? 2.0 : 4.0,
          ),
          Shadow(
            color: Colors.white.withValues(
              alpha: disabled ? (dark ? 0.04 : 0.24) : (dark ? 0.22 : 0.85),
            ),
            offset: const Offset(-1.25, -1.25),
            blurRadius: disabled ? 1.5 : 3.0,
          ),
        ],
      );
    }),
    // Keep the native focus/hover/pressed feedback visible, including when the
    // selected track uses a pale primary in a dark color scheme.
    overlayColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return Colors.transparent;
      if (states.contains(WidgetState.focused)) {
        return scheme.primary.withValues(alpha: dark ? 0.20 : 0.14);
      }
      if (states.contains(WidgetState.pressed)) {
        return scheme.primary.withValues(alpha: 0.12);
      }
      if (states.contains(WidgetState.hovered)) {
        return scheme.primary.withValues(alpha: 0.08);
      }
      return Colors.transparent;
    }),
  );
}

/// Keeps the shared colors and lighting for native adaptive switches.
///
/// Flutter's default Apple adaptation discards `ThemeData.switchTheme`. This
/// adaptation keeps that theme while leaving platform geometry and gestures
/// native. Add `const AppSwitchThemeAdaptation()` to `ThemeData.adaptations`.
class AppSwitchThemeAdaptation extends Adaptation<SwitchThemeData> {
  const AppSwitchThemeAdaptation();

  @override
  SwitchThemeData adapt(ThemeData theme, SwitchThemeData defaultValue) =>
      defaultValue;
}
