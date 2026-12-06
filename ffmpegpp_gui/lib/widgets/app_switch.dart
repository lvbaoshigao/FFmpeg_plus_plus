import 'package:material_ui/material_ui.dart';

/// Quiet native switch styling shared by standalone switches and list rows.
///
/// Keep Flutter's nullable onChanged, focus, keyboard, drag and accessibility
/// behavior. Vendor 1.17.3 GlassSwitch requires a non-null callback, which cannot
/// represent the disabled controls already used throughout the application.
SwitchThemeData appSwitchThemeFor(ColorScheme scheme) {
  final dark = scheme.brightness == Brightness.dark;
  final offTrack = Color.alphaBlend(
    scheme.onSurface.withValues(alpha: dark ? 0.12 : 0.08),
    scheme.surfaceContainerHighest,
  );
  final disabledTrack = Color.alphaBlend(
    scheme.onSurface.withValues(alpha: 0.04),
    scheme.surfaceContainerHighest,
  );
  final thumbFace = Color.lerp(scheme.surface, Colors.white, dark ? 0.86 : 1)!;

  double contrast(Color a, Color b) {
    final first = a.computeLuminance();
    final second = b.computeLuminance();
    return first > second
        ? (first + 0.05) / (second + 0.05)
        : (second + 0.05) / (first + 0.05);
  }

  Color faceFor(Set<WidgetState> states) {
    if (states.contains(WidgetState.disabled)) {
      return Color.lerp(thumbFace, disabledTrack, 0.45)!;
    }
    final track = states.contains(WidgetState.selected)
        ? scheme.primary
        : offTrack;
    if (contrast(thumbFace, track) >= 3) return thumbFace;
    // Pale custom accents and light inactive tracks need a neutral, darker face;
    // the thumb's position must remain identifiable without simulated shadows.
    if (contrast(scheme.onSurface, track) >= 3) return scheme.onSurface;
    return contrast(Colors.black, track) >= contrast(Colors.white, track)
        ? Colors.black
        : Colors.white;
  }

  return SwitchThemeData(
    materialTapTargetSize: MaterialTapTargetSize.padded,
    trackColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) {
        return states.contains(WidgetState.selected)
            ? Color.alphaBlend(
                scheme.primary.withValues(alpha: 0.22),
                disabledTrack,
              )
            : disabledTrack;
      }
      return states.contains(WidgetState.selected) ? scheme.primary : offTrack;
    }),
    trackOutlineColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return scheme.outlineVariant;
      if (states.contains(WidgetState.focused)) return scheme.onSurface;
      return states.contains(WidgetState.selected)
          ? Colors.transparent
          : scheme.outline;
    }),
    trackOutlineWidth: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused) ? 2 : 1,
    ),
    thumbColor: WidgetStateProperty.resolveWith(faceFor),
    // A consistent thumb diameter and its position distinguish both states
    // without embossed highlights or an extra glass layer inside form cards.
    thumbIcon: WidgetStateProperty.resolveWith(
      (states) => Icon(Icons.circle, size: 28, color: faceFor(states)),
    ),
    overlayColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return Colors.transparent;
      if (states.contains(WidgetState.focused)) {
        return scheme.onSurface.withValues(alpha: 0.12);
      }
      if (states.contains(WidgetState.pressed)) {
        return scheme.primary.withValues(alpha: 0.12);
      }
      if (states.contains(WidgetState.hovered)) {
        return scheme.onSurface.withValues(alpha: 0.06);
      }
      return Colors.transparent;
    }),
  );
}

/// Preserve shared colors on native adaptive switches without changing behavior.
class AppSwitchThemeAdaptation extends Adaptation<SwitchThemeData> {
  const AppSwitchThemeAdaptation();

  @override
  SwitchThemeData adapt(ThemeData theme, SwitchThemeData defaultValue) =>
      defaultValue;
}
