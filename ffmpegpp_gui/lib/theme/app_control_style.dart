import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show KeyDownEvent, KeyEvent, KeyUpEvent, LogicalKeyboardKey;

import 'app_accent_surface.dart';
import 'app_press_feedback.dart';

/// Shared raised / inset treatment for native buttons and custom edge controls.
/// Keep dimensions and gestures at the call site; all lighting lives here.
abstract final class AppControlStyle {
  static Color surface(ColorScheme scheme, {bool selected = false}) {
    if (selected) return AppAccentSurface.fromScheme(scheme).fill;
    return Color.alphaBlend(
      scheme.primary.withValues(
        alpha: scheme.brightness == Brightness.dark ? 0.07 : 0.045,
      ),
      scheme.surfaceContainerLow,
    );
  }

  static ButtonStyle buttonStyle(
    ColorScheme scheme, {
    bool emphasized = false,
    bool icon = false,
  }) => ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      final fill = surface(
        scheme,
        selected: emphasized || states.contains(WidgetState.selected),
      );
      return states.contains(WidgetState.disabled)
          ? Color.alphaBlend(
              scheme.onSurface.withValues(alpha: 0.04),
              scheme.surfaceContainerLow,
            )
          : fill;
    }),
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled)
          ? scheme.onSurface.withValues(alpha: 0.38)
          : scheme.primary,
    ),
    elevation: const WidgetStatePropertyAll(0),
    shadowColor: const WidgetStatePropertyAll(Colors.transparent),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    side: const WidgetStatePropertyAll(BorderSide.none),
    shape: WidgetStatePropertyAll(
      icon ? const CircleBorder() : const StadiumBorder(),
    ),
    overlayColor: AppPressFeedback.overlayColor(scheme),
    backgroundBuilder: backgroundBuilder,
  );

  /// Chips do not expose a background builder. A stateful shape paints the same
  /// lighting around their native ink without replacing their semantics.
  static OutlinedBorder chipShape(
    ColorScheme scheme, {
    OutlinedBorder shape = const StadiumBorder(),
  }) => WidgetStateOutlinedBorder.resolveWith(
    (states) => _ControlSurfaceBorder(
      scheme: scheme,
      shape: shape,
      pressed: states.contains(WidgetState.pressed),
      selected: states.contains(WidgetState.selected),
      enabled: !states.contains(WidgetState.disabled),
      focused: states.contains(WidgetState.focused),
      hovered: states.contains(WidgetState.hovered),
    ),
  );

  /// Reads the resolved native Material, so local size, shape and semantic color
  /// overrides still work without forking the shared lighting implementation.
  static Widget backgroundBuilder(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) => AppControlSurface(
    inheritMaterial: true,
    pressed: states.contains(WidgetState.pressed),
    selected: states.contains(WidgetState.selected),
    hovered: states.contains(WidgetState.hovered),
    focused: states.contains(WidgetState.focused),
    enabled: !states.contains(WidgetState.disabled),
    child: child ?? const SizedBox.shrink(),
  );
}

/// Paint-only surface: it never adds padding, a hit target or semantics.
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

  /// Edge lighting above an existing opaque or glass face, without a new fill.
  final bool overlay;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final material = inheritMaterial
        ? context.findAncestorWidgetOfExactType<Material>()
        : null;
    final inheritedColor = material?.color;
    final fill =
        color ??
        (inheritedColor != null && inheritedColor.a > 0.05
            ? Color.alphaBlend(inheritedColor, AppControlStyle.surface(scheme))
            : AppControlStyle.surface(scheme, selected: selected));
    final resolvedShape = material?.shape ?? shape;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: pressed || selected ? 1 : 0),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      builder: (context, depth, child) {
        final painter = _ControlSurfacePainter(
          fill: fill,
          accent: scheme.primary,
          dark: scheme.brightness == Brightness.dark,
          depth: depth,
          enabled: enabled,
          hovered: hovered,
          focused: focused,
          highContrast: MediaQuery.highContrastOf(context),
          shape: resolvedShape,
          textDirection: Directionality.of(context),
          paintFill: !overlay,
          reserveShadowSpace: inheritMaterial && !overlay,
        );
        return CustomPaint(
          painter: overlay ? null : painter,
          foregroundPainter: overlay ? painter : null,
          child: child,
        );
      },
      child: child,
    );
  }
}

/// Adds the shared lighting to controls that discard ButtonStyle layer builders
/// (notably native SegmentedButton), preserving every native child gesture.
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
        enabled: _enabled,
        pressed: _enabled && _pressed,
        focused: _focused,
        shape: widget.shape,
        child: widget.child,
      ),
    ),
  );
}

/// Native ink interaction for custom menu, title-bar and floating controls.
/// The original child determines layout, including compact desktop hit areas.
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
    this.focusNode,
    this.autofocus = false,
    this.mouseCursor,
    this.excludeFromSemantics = false,
    this.canRequestFocus = true,
    this.enableFeedback = true,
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
  final FocusNode? focusNode;
  final bool autofocus;
  final MouseCursor? mouseCursor;
  final bool excludeFromSemantics;
  final bool canRequestFocus;
  final bool enableFeedback;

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
      child: Material(
        type: MaterialType.transparency,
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
          overlayColor: AppPressFeedback.overlayColor(scheme),
          child: ValueListenableBuilder<Set<WidgetState>>(
            valueListenable: _states,
            builder: (context, states, child) => AppControlSurface(
              shape: shape is OutlinedBorder ? shape : const StadiumBorder(),
              color: widget.color,
              overlay: widget.overlay,
              selected: widget.selected,
              enabled: enabled,
              pressed: states.contains(WidgetState.pressed),
              hovered: states.contains(WidgetState.hovered),
              focused: states.contains(WidgetState.focused),
              child: child!,
            ),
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
    required this.accent,
    required this.dark,
    required this.depth,
    required this.enabled,
    required this.hovered,
    required this.focused,
    required this.highContrast,
    required this.shape,
    required this.textDirection,
    this.paintFill = true,
    this.reserveShadowSpace = false,
  });

  final Color fill;
  final Color accent;
  final bool dark;
  final double depth;
  final bool enabled;
  final bool hovered;
  final bool focused;
  final bool highContrast;
  final ShapeBorder shape;
  final TextDirection textDirection;
  final bool paintFill;
  final bool reserveShadowSpace;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final scale = (size.shortestSide / 40).clamp(0.45, 1.2);
    // Flutter clips native button background builders. A small shoulder keeps
    // both directional shadows inside that clip without changing hit targets.
    final rect = (Offset.zero & size).deflate(
      0.5 + (reserveShadowSpace ? 3.0 * scale : 0),
    );
    if (rect.isEmpty) return;
    final path = shape.getOuterPath(rect, textDirection: textDirection);
    final distance = 3.0 * scale;
    final blur = 4.0 * scale;
    final strength = enabled ? 1.0 : 0.24;
    final raised = (1 - depth) * strength;
    final light = Colors.white.withValues(
      alpha: (dark ? 0.075 : 0.88) * raised,
    );
    final shade = (dark ? Colors.black : const Color(0xFF7F8AA5)).withValues(
      alpha: (dark ? 0.40 : 0.28) * raised,
    );
    if (raised > 0.001) {
      if (!paintFill) {
        canvas.save();
        canvas.clipPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(rect.inflate(24))
            ..addPath(path, Offset.zero),
        );
      }
      final paint = Paint()
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
      canvas.drawPath(
        path.shift(Offset(-distance, -distance)),
        paint..color = light,
      );
      canvas.drawPath(
        path.shift(Offset(distance, distance)),
        paint..color = shade,
      );
      if (!paintFill) canvas.restore();
    }
    final face = hovered && enabled
        ? Color.alphaBlend(accent.withValues(alpha: 0.035), fill)
        : fill;
    final top = Color.lerp(
      face,
      Colors.white,
      (dark ? 0.025 : 0.12) * (1 - depth),
    )!;
    final bottom = Color.lerp(
      face,
      Colors.black,
      (dark ? 0.055 : 0.025) * (1 - depth),
    )!;
    if (paintFill) {
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [top, bottom],
          ).createShader(rect),
      );
    }
    if (depth > 0.001) {
      canvas.save();
      canvas.clipPath(path);
      final extent = rect.inflate(math.max(20, blur * 6));
      final paint = Paint()
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur * 0.85);
      Path outside(Offset shift) => Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(extent)
        ..addPath(path.shift(shift), Offset.zero);
      canvas.drawPath(
        outside(Offset(distance, distance)),
        paint
          ..color = (dark ? Colors.black : const Color(0xFF79859E)).withValues(
            alpha: (dark ? 0.56 : 0.38) * depth * strength,
          ),
      );
      canvas.drawPath(
        outside(Offset(-distance, -distance)),
        paint
          ..color = Colors.white.withValues(
            alpha: (dark ? 0.12 : 0.85) * depth * strength,
          ),
      );
      canvas.restore();
    }
    final rim = focused || highContrast
        ? accent.withValues(alpha: enabled ? 0.8 : 0.3)
        : Color.lerp(
            Colors.white,
            accent,
            dark ? 0.55 : 0.12,
          )!.withValues(alpha: (dark ? 0.10 : 0.42) * strength);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = focused || highContrast ? 1.5 : 0.7
        ..color = rim,
    );
  }

  @override
  bool shouldRepaint(_ControlSurfacePainter oldDelegate) =>
      oldDelegate.fill != fill ||
      oldDelegate.accent != accent ||
      oldDelegate.dark != dark ||
      oldDelegate.depth != depth ||
      oldDelegate.enabled != enabled ||
      oldDelegate.hovered != hovered ||
      oldDelegate.focused != focused ||
      oldDelegate.highContrast != highContrast ||
      oldDelegate.shape != shape ||
      oldDelegate.textDirection != textDirection ||
      oldDelegate.paintFill != paintFill ||
      oldDelegate.reserveShadowSpace != reserveShadowSpace;
}

/// Shared lighting for chip shapes. Paints only at the rim, keeping labels clear.
class _ControlSurfaceBorder extends OutlinedBorder {
  const _ControlSurfaceBorder({
    required this.scheme,
    required this.shape,
    required this.pressed,
    required this.selected,
    required this.enabled,
    required this.focused,
    required this.hovered,
    super.side,
  });

  final ColorScheme scheme;
  final OutlinedBorder shape;
  final bool pressed;
  final bool selected;
  final bool enabled;
  final bool focused;
  final bool hovered;

  @override
  EdgeInsetsGeometry get dimensions => shape.copyWith(side: side).dimensions;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => shape
      .copyWith(side: side)
      .getInnerPath(rect, textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      shape.getOuterPath(rect, textDirection: textDirection);

  @override
  _ControlSurfaceBorder copyWith({BorderSide? side}) => _ControlSurfaceBorder(
    scheme: scheme,
    shape: shape,
    pressed: pressed,
    selected: selected,
    enabled: enabled,
    focused: focused,
    hovered: hovered,
    side: side ?? this.side,
  );

  @override
  ShapeBorder scale(double t) => _ControlSurfaceBorder(
    scheme: scheme,
    shape: shape.scale(t) as OutlinedBorder,
    pressed: pressed,
    selected: selected,
    enabled: enabled,
    focused: focused,
    hovered: hovered,
    side: side.scale(t),
  );

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    canvas.save();
    canvas.translate(rect.left, rect.top);
    _ControlSurfacePainter(
      fill: AppControlStyle.surface(scheme, selected: selected),
      accent: scheme.primary,
      dark: scheme.brightness == Brightness.dark,
      depth: pressed || selected ? 1 : 0,
      enabled: enabled,
      hovered: hovered,
      focused: focused,
      highContrast: false,
      shape: shape,
      textDirection: textDirection ?? TextDirection.ltr,
      paintFill: false,
    ).paint(canvas, rect.size);
    // Preserve a caller's focus/semantic outline as well as the shared lighting.
    if (side != BorderSide.none) {
      shape
          .copyWith(side: side)
          .paint(canvas, Offset.zero & rect.size, textDirection: textDirection);
    }
    canvas.restore();
  }

  @override
  bool operator ==(Object other) =>
      other is _ControlSurfaceBorder &&
      other.scheme == scheme &&
      other.shape == shape &&
      other.pressed == pressed &&
      other.selected == selected &&
      other.enabled == enabled &&
      other.focused == focused &&
      other.hovered == hovered &&
      other.side == side;

  @override
  int get hashCode => Object.hash(
    scheme,
    shape,
    pressed,
    selected,
    enabled,
    focused,
    hovered,
    side,
  );
}
