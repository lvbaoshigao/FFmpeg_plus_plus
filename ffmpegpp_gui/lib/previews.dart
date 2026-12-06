import 'package:flutter/widget_previews.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';

import 'theme/app_design_tokens.dart';
import 'widgets/app_search_field.dart';

@Preview(
  name: 'Settings search · light',
  group: 'Configured surfaces',
  size: Size(480, 180),
  brightness: Brightness.light,
)
@Preview(
  name: 'Settings search · dark',
  group: 'Configured surfaces',
  size: Size(480, 180),
  brightness: Brightness.dark,
)
@Preview(
  name: 'Settings search · large text',
  group: 'Configured surfaces',
  size: Size(320, 220),
  textScaleFactor: 2,
)
Widget settingsSearchPreview() => const SettingsSearchPreview();

/// Exercises the same search field as SettingsPage with no native dependencies.
class SettingsSearchPreview extends StatefulWidget {
  const SettingsSearchPreview({super.key});

  @override
  State<SettingsSearchPreview> createState() => _SettingsSearchPreviewState();
}

class _SettingsSearchPreviewState extends State<SettingsSearchPreview> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.brightnessOf(context);
    final scheme = AppDesignTokens.applySurfaces(
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF267E74),
        brightness: brightness,
      ),
    );
    return Theme(
      data: ThemeData(colorScheme: scheme),
      child: Material(
        color: scheme.surface,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: AppDesignTokens.menuSurface(scheme),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: glass.GlassAccessibilityScope(
                    child: AppSearchField(
                      controller: _controller,
                      focusNode: _focus,
                      hint: 'Search settings…',
                      clearLabel: 'Clear search',
                      onChanged: (_) {},
                      onClear: _controller.clear,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
