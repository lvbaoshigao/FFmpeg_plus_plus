import 'package:flutter/widget_previews.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';

import 'theme/app_control_style.dart';
import 'theme/app_design_tokens.dart';
import 'theme/app_press_feedback.dart';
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
  const SettingsSearchPreview({super.key, this.inline = false});

  final bool inline;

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
                      inline: widget.inline,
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

@Preview(
  name: 'Model search · inline',
  group: 'Configured surfaces',
  size: Size(375, 180),
  brightness: Brightness.dark,
)
Widget inlineSearchPreview() => const SettingsSearchPreview(inline: true);

@Preview(
  name: 'Control motion · light',
  group: 'Interactions',
  size: Size(375, 300),
  brightness: Brightness.light,
)
@Preview(
  name: 'Control motion · dark',
  group: 'Interactions',
  size: Size(375, 300),
  brightness: Brightness.dark,
)
Widget controlMotionPreview() => const ControlMotionPreview();

@Preview(
  name: 'Control motion · reduced',
  group: 'Interactions',
  size: Size(320, 380),
  textScaleFactor: 2,
)
Widget reducedControlMotionPreview() =>
    const ControlMotionPreview(reduced: true);

class ControlMotionPreview extends StatefulWidget {
  const ControlMotionPreview({super.key, this.reduced = false});

  final bool reduced;

  @override
  State<ControlMotionPreview> createState() => _ControlMotionPreviewState();
}

class _ControlMotionPreviewState extends State<ControlMotionPreview> {
  bool _selected = false;

  @override
  Widget build(BuildContext context) {
    final scheme = AppDesignTokens.applySurfaces(
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF5E6AD2),
        brightness: Theme.brightnessOf(context),
      ),
    );
    final base = ThemeData(colorScheme: scheme);
    final theme = base.copyWith(
      splashFactory: AppPressFeedback.splashFactory,
      highlightColor: Colors.transparent,
      filledButtonTheme: FilledButtonThemeData(
        style: AppControlStyle.buttonStyle(scheme, emphasized: true),
      ),
      textButtonTheme: TextButtonThemeData(
        style: AppControlStyle.buttonStyle(
          scheme,
          appearance: AppControlAppearance.flat,
        ),
      ),
    );
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations:
            widget.reduced || MediaQuery.disableAnimationsOf(context),
      ),
      child: Theme(
        data: theme,
        child: AppPressTheme(
          child: Material(
            color: scheme.surface,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  Text(
                    _selected ? '已选择' : '未选择',
                    style: theme.textTheme.bodyLarge,
                  ),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      FilledButton(
                        onPressed: () => setState(() => _selected = !_selected),
                        child: const Text('切换'),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _selected = false),
                        child: const Text('重置'),
                      ),
                      Semantics(
                        label: '选择',
                        selected: _selected,
                        child: AppControl(
                          pressMotion: true,
                          selected: _selected,
                          onTap: () => setState(() => _selected = !_selected),
                          borderRadius: BorderRadius.circular(24),
                          child: SizedBox.square(
                            dimension: 48,
                            child: Icon(_selected ? Icons.check : Icons.add),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
