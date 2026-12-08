import 'package:flutter/services.dart'
    show KeyDownEvent, KeyEvent, KeyUpEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import 'app_accent_surface.dart';
import 'app_design_tokens.dart';
import 'app_interaction_motion.dart';
import 'app_press_feedback.dart';
import 'app_surface_style.dart';

/// Filled controls have a quiet face; navigation and menu rows stay transparent.
enum AppControlAppearance { surface, flat }

/// Shared interaction and color tokens, with an explicit visual hierarchy.
abstract final class AppControlStyle {
  static Color surface(
    ColorScheme scheme, {
    bool selected = false,
    bool glass = false,
  }) {
    if (selected) return AppAccentSurface.fromScheme(scheme, glass: glass).fill;
    if (glass) {
      return scheme.onSurface.withValues(
        alpha: scheme.brightness == Brightness.dark ? 0.07 : 0.045,
      );
    }
    return scheme.surfaceContainerLow;
  }

  static ButtonStyle buttonStyle(
    ColorScheme scheme, {
    bool emphasized = false,
    bool icon = false,
    bool outlined = false,
    bool glass = false,
    AppControlAppearance appearance = AppControlAppearance.surface,
  }) {
    final flat = appearance == AppControlAppearance.flat;
    final accent = AppAccentSurface.fromScheme(scheme, glass: glass);
    return ButtonStyle(
      backgroundColor: icon && flat
          ? null
          : WidgetStateProperty.resolveWith((states) {
              if (flat || outlined) return Colors.transparent;
              if (states.contains(WidgetState.disabled)) {
                if (glass) return scheme.onSurface.withValues(alpha: 0.035);
                return Color.alphaBlend(
                  scheme.onSurface.withValues(alpha: 0.04),
                  scheme.surfaceContainerLow,
                );
              }
              return surface(
                scheme,
                selected: emphasized || states.contains(WidgetState.selected),
                glass: glass,
              );
            }),
      foregroundColor: icon && flat
          ? null
          : WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? scheme.onSurface.withValues(alpha: 0.38)
                  : emphasized || glass
                  ? accent.foreground
                  : scheme.primary,
            ),
      elevation: const WidgetStatePropertyAll(0),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      side: icon && flat
          ? null
          : WidgetStateProperty.resolveWith((states) {
              if (flat) return BorderSide.none;
              if (states.contains(WidgetState.disabled)) {
                return BorderSide(
                  color: scheme.onSurface.withValues(alpha: 0.10),
                );
              }
              return BorderSide(
                color: emphasized || states.contains(WidgetState.selected)
                    ? accent.border
                    : scheme.outlineVariant.withValues(alpha: 0.65),
              );
            }),
      shape: WidgetStatePropertyAll(
        icon
            ? const CircleBorder()
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  AppDesignTokens.controlRadius,
                ),
              ),
      ),
      overlayColor: AppPressFeedback.overlayColor(scheme),
      // Material owns the fill and border. Only the keyboard focus ring is
      // painted above it, so transparent and semantic overrides stay intact.
      backgroundBuilder: flat ? flatBackgroundBuilder : backgroundBuilder,
    );
  }

  static OutlinedBorder chipShape(
    ColorScheme scheme, {
    OutlinedBorder shape = const StadiumBorder(),
    bool glass = false,
  }) => WidgetStateOutlinedBorder.resolveWith((states) {
    final disabled = states.contains(WidgetState.disabled);
    final focused = states.contains(WidgetState.focused);
    final selected = states.contains(WidgetState.selected);
    return shape.copyWith(
      side: BorderSide(
        color: disabled
            ? scheme.onSurface.withValues(alpha: 0.10)
            : focused
            ? scheme.primary
            : selected
            ? AppAccentSurface.fromScheme(scheme, glass: glass).border
            : scheme.outlineVariant.withValues(alpha: 0.65),
        width: focused ? 1.5 : 1,
      ),
    );
  });

  static Widget backgroundBuilder(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) => _nativeBackground(context, states, child, AppControlAppearance.surface);

  static Widget flatBackgroundBuilder(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) => _nativeBackground(context, states, child, AppControlAppearance.flat);

  static Widget _nativeBackground(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
    AppControlAppearance appearance,
  ) {
    final surface = AppControlSurface(
      inheritMaterial: true,
      overlay: true,
      appearance: appearance,
      pressed: states.contains(WidgetState.pressed),
      selected: states.contains(WidgetState.selected),
      hovered: states.contains(WidgetState.hovered),
      focused: states.contains(WidgetState.focused),
      enabled: !states.contains(WidgetState.disabled),
      child: child ?? const SizedBox.shrink(),
    );
    // Native menu rows use ink and focus feedback; only their trigger is tactile.
    if (context.findAncestorWidgetOfExactType<MenuItemButton>() != null ||
        context.findAncestorWidgetOfExactType<SubmenuButton>() != null) {
      return surface;
    }
    // The native Material and its hit target stay owned by the button. Its
    // backgroundBuilder animates the label, preserving semantic color overrides.
    return AppPressMotion(
      pressed: states.contains(WidgetState.pressed),
      enabled: !states.contains(WidgetState.disabled),
      child: surface,
    );
  }
}

/// Paint-only surface: no padding, hit target, semantics or layout changes.
class AppControlSurface extends StatelessWidget {
  const AppControlSurface({
    super.key,
    required this.child,
    this.pressed = false,
    this.selected = false,
    this.hovered = false,
    this.focused = false,
    this.enabled = true,
    this.color,
    this.shape = const StadiumBorder(),
    this.inheritMaterial = false,
    this.overlay = false,
    this.appearance = AppControlAppearance.surface,
  });

  final Widget child;
  final bool pressed;
  final bool selected;
  final bool hovered;
  final bool focused;
  final bool enabled;
  final Color? color;
  final OutlinedBorder shape;
  final bool inheritMaterial;
  final bool overlay;
  final AppControlAppearance appearance;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final material = inheritMaterial
        ? context.findAncestorWidgetOfExactType<Material>()
        : null;
    final flat = appearance == AppControlAppearance.flat;
    final fill =
        color ??
        material?.color ??
        (flat
            ? selected && enabled
                  ? scheme.primary.withValues(alpha: 0.12)
                  : Colors.transparent
            : AppControlStyle.surface(
                scheme,
                selected: selected,
                glass:
                    AppSurfaceTheme.of(context).isTranslucent &&
                    !MediaQuery.highContrastOf(context),
              ));
    final paintsFace = !overlay && (!flat || fill.a > 0);
    // Native ink owns hover/press animation. Quiet controls have no surface
    // painter at all, and existing glass/material faces are never painted twice.
    // Keep the wrapper stable so focus changes cannot remount a stateful child.
    return _ControlFocusPaint(
      painter: paintsFace
          ? _ControlSurfacePainter(
              fill: fill,
              scheme: scheme,
              press: enabled && pressed ? 1 : 0,
              enabled: enabled,
              hovered: hovered,
              focused: false,
              highContrast: false,
              shape: material?.shape ?? shape,
              textDirection: Directionality.of(context),
              paintFill: true,
              drawBorder: !flat,
            )
          : null,
      foregroundPainter: focused && enabled
          ? _ControlSurfacePainter(
              fill: fill,
              scheme: scheme,
              press: 0,
              enabled: enabled,
              hovered: false,
              focused: true,
              highContrast: MediaQuery.highContrastOf(context),
              shape: material?.shape ?? shape,
              textDirection: Directionality.of(context),
              paintFill: false,
              drawBorder: false,
            )
          : null,
      child: child,
    );
  }
}

/// Keeps focus visible for keyboard input without turning a touched button into
/// a field-like outlined control. Only the currently focused painter listens.
class _ControlFocusPaint extends StatefulWidget {
  const _ControlFocusPaint({
    required this.child,
    this.painter,
    this.foregroundPainter,
  });

  final Widget child;
  final CustomPainter? painter;
  final CustomPainter? foregroundPainter;

  @override
  State<_ControlFocusPaint> createState() => _ControlFocusPaintState();
}

class _ControlFocusPaintState extends State<_ControlFocusPaint> {
  bool _listening = false;

  void _highlightChanged(FocusHighlightMode mode) => setState(() {});

  void _syncListener() {
    final listen = widget.foregroundPainter != null;
    if (_listening == listen) return;
    _listening = listen;
    if (listen) {
      FocusManager.instance.addHighlightModeListener(_highlightChanged);
    } else {
      FocusManager.instance.removeHighlightModeListener(_highlightChanged);
    }
  }

  @override
  void initState() {
    super.initState();
    _syncListener();
  }

  @override
  void didUpdateWidget(_ControlFocusPaint oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncListener();
  }

  @override
  void dispose() {
    if (_listening) {
      FocusManager.instance.removeHighlightModeListener(_highlightChanged);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: widget.painter,
    foregroundPainter:
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional
        ? widget.foregroundPainter
        : null,
    child: widget.child,
  );
}

/// Preserves native segment gestures while supplying keyboard focus feedback.
class AppControlGroup extends StatefulWidget {
  const AppControlGroup({
    super.key,
    required this.child,
    this.shape = const StadiumBorder(),
  });

  final Widget child;
  final OutlinedBorder shape;

  @override
  State<AppControlGroup> createState() => _AppControlGroupState();
}

class _AppControlGroupState extends State<AppControlGroup> {
  int? _pointer;
  Offset? _origin;
  bool _pressed = false;
  bool _focused = false;

  bool get _enabled {
    final child = widget.child;
    return child is! SegmentedButton ||
        ((child as dynamic).onSelectionChanged != null &&
            child.segments.any((segment) => segment.enabled));
  }

  void _setPressed(bool value) {
    if (value && !_enabled) return;
    if (_pressed != value) setState(() => _pressed = value);
  }

  void _release() {
    _pointer = null;
    _origin = null;
    _setPressed(false);
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) {
      setState(() => _focused = focused);
      if (!focused) _release();
    },
    onKeyEvent: (FocusNode node, KeyEvent event) {
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.space ||
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter) {
        if (event is KeyDownEvent) _setPressed(true);
        if (event is KeyUpEvent) _setPressed(false);
      }
      return KeyEventResult.ignored;
    },
    child: Listener(
      onPointerDown: (event) {
        if (_pointer != null || !_enabled) return;
        _pointer = event.pointer;
        _origin = event.position;
        _setPressed(true);
      },
      onPointerMove: (event) {
        if (event.pointer == _pointer &&
            _origin != null &&
            (event.position - _origin!).distance > 18) {
          _release();
        }
      },
      onPointerUp: (event) {
        if (event.pointer == _pointer) _release();
      },
      onPointerCancel: (event) {
        if (event.pointer == _pointer) _release();
      },
      child: AppControlSurface(
        overlay: true,
        appearance: AppControlAppearance.flat,
        enabled: _enabled,
        pressed: _enabled && _pressed,
        focused: _focused,
        shape: widget.shape,
        child: widget.child,
      ),
    ),
  );
}

/// Native ink interaction for custom controls; flat unless a face is requested.
class AppControl extends StatefulWidget {
  const AppControl({
    super.key,
    required this.child,
    this.onTap,
    this.onSecondaryTap,
    this.onDoubleTap,
    this.onLongPress,
    this.onHover,
    this.onFocusChange,
    this.borderRadius,
    this.customBorder,
    this.color,
    this.selected = false,
    this.overlay = false,
    this.appearance = AppControlAppearance.flat,
    this.focusNode,
    this.autofocus = false,
    this.mouseCursor,
    this.excludeFromSemantics = false,
    this.canRequestFocus = true,
    this.enableFeedback = true,
    this.overlayColor,
    this.pressMotion,
    this.pressedScale = 0.96,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onSecondaryTap;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onHover;
  final ValueChanged<bool>? onFocusChange;
  final BorderRadius? borderRadius;
  final ShapeBorder? customBorder;
  final Color? color;
  final bool selected;
  final bool overlay;
  final AppControlAppearance appearance;
  final FocusNode? focusNode;
  final bool autofocus;
  final MouseCursor? mouseCursor;
  final bool excludeFromSemantics;
  final bool canRequestFocus;
  final bool enableFeedback;
  final WidgetStateProperty<Color?>? overlayColor;

  /// Defaults to filled controls. Flat rows retain their native highlight.
  final bool? pressMotion;
  final double pressedScale;

  @override
  State<AppControl> createState() => _AppControlState();
}

class _AppControlState extends State<AppControl> {
  final _states = WidgetStatesController();

  @override
  void dispose() {
    _states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled =
        widget.onTap != null ||
        widget.onSecondaryTap != null ||
        widget.onDoubleTap != null ||
        widget.onLongPress != null;
    final shape =
        widget.customBorder ??
        (widget.borderRadius == null
            ? const StadiumBorder()
            : RoundedRectangleBorder(borderRadius: widget.borderRadius!));
    return Semantics(
      button: !widget.excludeFromSemantics,
      enabled: enabled,
      selected: widget.selected ? true : null,
      child: Material(
        type: MaterialType.transparency,
        // Material inserts its own DefaultTextStyle. Preserve the inherited
        // card reading treatment (notably glyph-edge shadows) across controls.
        textStyle: DefaultTextStyle.of(context).style,
        child: InkWell(
          onTap: widget.onTap,
          onSecondaryTap: widget.onSecondaryTap,
          onDoubleTap: widget.onDoubleTap,
          onLongPress: widget.onLongPress,
          onHover: widget.onHover,
          onFocusChange: widget.onFocusChange,
          customBorder: shape,
          borderRadius: widget.borderRadius,
          statesController: _states,
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          mouseCursor: widget.mouseCursor,
          excludeFromSemantics: widget.excludeFromSemantics,
          canRequestFocus: widget.canRequestFocus,
          enableFeedback: widget.enableFeedback,
          overlayColor:
              widget.overlayColor ?? AppPressFeedback.overlayColor(scheme),
          child: ValueListenableBuilder<Set<WidgetState>>(
            valueListenable: _states,
            builder: (context, states, child) {
              final surface = AppControlSurface(
                shape: shape is OutlinedBorder ? shape : const StadiumBorder(),
                color: widget.color,
                overlay: widget.overlay,
                appearance: widget.appearance,
                selected: widget.selected,
                enabled: enabled,
                pressed: states.contains(WidgetState.pressed),
                hovered: states.contains(WidgetState.hovered),
                focused: states.contains(WidgetState.focused),
                child: child!,
              );
              final motion =
                  widget.pressMotion ??
                  widget.appearance == AppControlAppearance.surface;
              return motion
                  ? AppPressMotion(
                      pressed: states.contains(WidgetState.pressed),
                      enabled: enabled,
                      pressedScale: widget.pressedScale,
                      child: surface,
                    )
                  : surface;
            },
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _ControlSurfacePainter extends CustomPainter {
  const _ControlSurfacePainter({
    required this.fill,
    required this.scheme,
    required this.press,
    required this.enabled,
    required this.hovered,
    required this.focused,
    required this.highContrast,
    required this.shape,
    required this.textDirection,
    required this.paintFill,
    required this.drawBorder,
  });

  final Color fill;
  final ColorScheme scheme;
  final double press;
  final bool enabled;
  final bool hovered;
  final bool focused;
  final bool highContrast;
  final ShapeBorder shape;
  final TextDirection textDirection;
  final bool paintFill;
  final bool drawBorder;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final focus = focused && enabled;
    final width = focus && highContrast
        ? 2.0
        : focus
        ? 1.5
        : 1.0;
    final rect = (Offset.zero & size).deflate(width / 2);
    if (rect.isEmpty) return;
    final path = shape.getOuterPath(rect, textDirection: textDirection);
    if (paintFill) {
      final stateAlpha = enabled ? (hovered ? 0.04 : 0.0) + press * 0.055 : 0.0;
      final face = stateAlpha > 0
          ? Color.alphaBlend(
              scheme.onSurface.withValues(alpha: stateAlpha),
              fill,
            )
          : fill;
      canvas.drawPath(path, Paint()..color = face);
    }
    if (focus || drawBorder) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = focus
              ? scheme.primary
              : scheme.outlineVariant.withValues(alpha: enabled ? 0.65 : 0.25),
      );
    }
  }

  @override
  bool shouldRepaint(_ControlSurfacePainter old) =>
      old.fill != fill ||
      old.scheme != scheme ||
      old.press != press ||
      old.enabled != enabled ||
      old.hovered != hovered ||
      old.focused != focused ||
      old.highContrast != highContrast ||
      old.shape != shape ||
      old.textDirection != textDirection ||
      old.paintFill != paintFill ||
      old.drawBorder != drawBorder;
}
