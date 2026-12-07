import 'package:flutter/widget_previews.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';

import 'theme/app_control_style.dart';
import 'theme/app_design_tokens.dart';
import 'theme/app_press_feedback.dart';
import 'widgets/app_menu_morph_surface.dart';
import 'widgets/app_menu_transition.dart';
import 'widgets/app_search_field.dart';
import 'widgets/reading_glass_surface.dart';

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

@Preview(
  name: 'Liquid surface · light',
  group: 'Configured surfaces',
  size: Size(480, 480),
  brightness: Brightness.light,
)
@Preview(
  name: 'Liquid surface · dark',
  group: 'Configured surfaces',
  size: Size(480, 480),
  brightness: Brightness.dark,
)
@Preview(
  name: 'Liquid surface · compact large text',
  group: 'Configured surfaces',
  size: Size(320, 620),
  textScaleFactor: 2,
)
Widget liquidSurfacePreview() => const LiquidSurfacePreview();

/// Uses the production panel renderer without AppState or native plugins.
class LiquidSurfacePreview extends StatefulWidget {
  const LiquidSurfacePreview({super.key});

  @override
  State<LiquidSurfacePreview> createState() => _LiquidSurfacePreviewState();
}

class _LiquidSurfacePreviewState extends State<LiquidSurfacePreview> {
  bool _reduceTransparency = false;
  bool _reduceMotion = false;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.brightnessOf(context);
    final scheme = AppDesignTokens.applySurfaces(
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF5E6AD2),
        brightness: brightness,
      ),
    );
    final settings =
        (brightness == Brightness.dark
                ? glass.LiquidGlassSettings.ios27Dark
                : glass.LiquidGlassSettings.ios27Light)
            .copyWith(
              glassColor: AppDesignTokens.content(brightness).withAlpha(110),
              blur: 8,
            );
    return Theme(
      data: ThemeData(colorScheme: scheme),
      child: Material(
        color: scheme.surface,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilterChip(
                    label: const Text('Reduce transparency'),
                    selected: _reduceTransparency,
                    onSelected: (value) =>
                        setState(() => _reduceTransparency = value),
                  ),
                  FilterChip(
                    label: const Text('Reduce motion'),
                    selected: _reduceMotion,
                    onSelected: (value) =>
                        setState(() => _reduceMotion = value),
                  ),
                ],
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [scheme.primary, scheme.tertiary, scheme.secondary],
                    stops: const [0, 0.45, 1],
                  ),
                  borderRadius: BorderRadius.circular(30),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 40,
                  ),
                  child: glass.GlassAccessibilityScope(
                    reduceTransparency: _reduceTransparency,
                    reduceMotion: _reduceMotion,
                    child: ReadingGlassSurface(
                      settings: settings,
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 12,
                        children: [
                          Text(
                            'Export profile',
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'H.264 · 1080p',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                          Text(
                            _reduceTransparency
                                ? 'Opaque fallback'
                                : _reduceMotion
                                ? 'Static liquid material'
                                : 'Liquid material',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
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

@Preview(
  name: 'Menu fission · light',
  group: 'Interactions',
  size: Size(390, 520),
  brightness: Brightness.light,
)
@Preview(
  name: 'Menu fission · dark',
  group: 'Interactions',
  size: Size(390, 520),
  brightness: Brightness.dark,
)
@Preview(
  name: 'Menu fission · compact large text',
  group: 'Interactions',
  size: Size(320, 680),
  textScaleFactor: 2,
)
Widget menuFissionPreview() => const MenuFissionPreview();

/// Runs the production reveal with a native-independent menu fixture.
class MenuFissionPreview extends StatefulWidget {
  const MenuFissionPreview({super.key});

  @override
  State<MenuFissionPreview> createState() => _MenuFissionPreviewState();
}

class _MenuFissionPreviewState extends State<MenuFissionPreview>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: AppMenuMotion.openDuration,
    reverseDuration: AppMenuMotion.closeDuration,
  );
  bool _open = false;
  bool _reduced = false;
  String _selection = '自动排列';
  final _sourceIcon = GlobalKey();
  final _panel = GlobalKey();

  Rect _sourceRect = Rect.zero;
  Rect _sourceInPanel(Size _) => _sourceRect;

  void _setOpen(bool value) {
    // Measure across siblings only at the interaction boundary, outside layout.
    final source = appMenuGlobalRectOf(_sourceIcon.currentContext);
    final panel = appMenuGlobalRectOf(_panel.currentContext);
    if (source != null && panel != null) {
      _sourceRect = source.shift(-panel.topLeft);
    }
    setState(() => _open = value);
    if (_reduced || MediaQuery.disableAnimationsOf(context)) {
      _controller.value = value ? 1 : 0;
    } else if (value) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = AppDesignTokens.applySurfaces(
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF5E6AD2),
        brightness: Theme.brightnessOf(context),
      ),
    );
    return Theme(
      data: ThemeData(colorScheme: scheme),
      child: Material(
        color: scheme.surface,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              FilterChip(
                label: const Text('减少动态效果'),
                selected: _reduced,
                onSelected: (value) {
                  setState(() => _reduced = value);
                  if (value) _controller.value = _open ? 1 : 0;
                },
              ),
              Semantics(
                expanded: _open,
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton.icon(
                    key: const ValueKey('preview-menu-trigger'),
                    onPressed: () => _setOpen(!_open),
                    icon: Icon(Icons.more_horiz, key: _sourceIcon),
                    label: const Text('画布操作'),
                  ),
                ),
              ),
              AnimatedBuilder(
                animation: _controller,
                builder: (context, child) => Visibility(
                  visible: !_controller.isDismissed,
                  maintainState: true,
                  child: IgnorePointer(
                    ignoring: !_open,
                    child: ExcludeSemantics(
                      excluding: !_open,
                      child: AppMenuTransition(
                        animation: _controller,
                        alignment: Alignment.topRight,
                        sourceRectForSize: _sourceInPanel,
                        reduceMotion: _reduced,
                        child: child!,
                      ),
                    ),
                  ),
                ),
                child: KeyedSubtree(
                  key: const ValueKey('preview-menu-surface'),
                  child: Builder(
                    builder: (context) {
                      final motion = AppMenuRevealScope.maybeOf(context)!;
                      return AppMenuMorphSurface(
                        key: _panel,
                        time: motion.time,
                        sourceRectForSize: motion.sourceRectForSize!,
                        radius: AppDesignTokens.menuRadius,
                        border: BorderSide(
                          color: scheme.outlineVariant.withAlpha(128),
                          width: 0.6,
                        ),
                        shadowColor: Colors.black.withAlpha(35),
                        surface: ColoredBox(
                          color: AppDesignTokens.content(scheme.brightness),
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          child: Opacity(
                            opacity: motion.contentOpacity,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final action in ['自动排列', '适应画布', '添加节点'])
                                  ListTile(
                                    title: Text(action),
                                    trailing: Icon(
                                      _selection == action
                                          ? Icons.check
                                          : Icons.chevron_right,
                                    ),
                                    onTap: () {
                                      setState(() => _selection = action);
                                      _setOpen(false);
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              Text(
                '已选择：$_selection',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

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
