import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';

/// Prepares the official glass renderer once per Flutter engine.
/// Desktop quality is capped by the library; unsupported shaders keep its
/// frosted fallback instead of preventing the media workspace from opening.
Future<void>? _initialization;

Future<void> initializeAppGlass() => _initialization ??= _initializeAppGlass();

Future<void> _initializeAppGlass() async {
  try {
    await glass.LiquidGlassWidgets.initialize();
  } catch (error) {
    debugPrint('Liquid Glass warm-up unavailable; using fallback: $error');
  }
}

/// One glass vocabulary for the main window, its routes and detached panels.
///
/// Mount below MaterialApp's Theme and AppMotion, but above the Navigator. This
/// keeps overlays in the same appearance/accessibility context as their trigger
/// and avoids independently wrapped, nested glass layers in individual pages.
class AppGlassTheme extends StatelessWidget {
  const AppGlassTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return glass.LiquidGlassWidgets.wrap(
      theme: glass.GlassThemeData.ios27(brightness: theme.brightness),
      brightnessResolver: Theme.maybeBrightnessOf,
      respectSystemAccessibility: true,
      adaptiveQuality: true,
      child: glass.GlassAccessibilityScope(
        child: Material(
          type: MaterialType.transparency,
          textStyle: theme.textTheme.bodyMedium,
          child: child,
        ),
      ),
    );
  }
}
