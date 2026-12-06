import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

/// Motion shared by controls, independent of app state and material rendering.
abstract final class AppInteractionMotion {
  static const pressDuration = Duration(milliseconds: 95);
  static const stateDuration = Duration(milliseconds: 180);

  // A short, restrained overshoot makes release feel responsive to touch.
  static final releaseSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 620,
    ratio: 0.62,
  );
  static final selectionSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 540,
    ratio: 0.86,
  );
  static final searchSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 430,
    ratio: 1,
  );

  static bool reduceMotionOf(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);
}

/// Retargets from the current position and velocity, keeping [child] mounted.
/// There are no gesture, focus, semantics or per-frame setState handlers here.
class AppInteractionTransition extends StatefulWidget {
  const AppInteractionTransition({
    super.key,
    required this.value,
    required this.builder,
    this.child,
    this.spring,
    this.duration,
    this.curve = Curves.easeOutCubic,
    this.reduceMotion = false,
  });

  final double value;
  final Widget Function(BuildContext, double, Widget?) builder;
  final Widget? child;
  final SpringDescription? spring;
  final Duration? duration;
  final Curve curve;
  final bool reduceMotion;

  @override
  State<AppInteractionTransition> createState() =>
      _AppInteractionTransitionState();
}

class _AppInteractionTransitionState extends State<AppInteractionTransition>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController.unbounded(
    vsync: this,
    value: widget.value,
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updatePreference();
  }

  void _updatePreference() {
    _reduced =
        widget.reduceMotion || AppInteractionMotion.reduceMotionOf(context);
    if (_reduced) {
      _controller.stop();
      _controller.value = widget.value;
    }
  }

  @override
  void didUpdateWidget(AppInteractionTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updatePreference();
    if (_reduced || oldWidget.value == widget.value) return;
    final duration = widget.duration;
    if (duration != null) {
      _controller.animateTo(
        widget.value,
        duration: duration,
        curve: widget.curve,
      );
    } else {
      _controller.animateWith(
        SpringSimulation(
          widget.spring ?? AppInteractionMotion.selectionSpring,
          _controller.value,
          widget.value,
          _controller.velocity,
          tolerance: const Tolerance(distance: 0.0001, velocity: 0.001),
        ),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    child: widget.child,
    builder: (context, child) => widget.builder(
      context,
      _reduced ? widget.value : _controller.value,
      child,
    ),
  );
}

class _PressMotionScope extends InheritedWidget {
  const _PressMotionScope({required super.child});

  @override
  bool updateShouldNotify(_PressMotionScope oldWidget) => false;
}

/// Visual response driven by the existing control's pressed state.
/// The original hit region, activation and semantic node keep ownership.
class AppPressMotion extends StatefulWidget {
  const AppPressMotion({
    super.key,
    required this.pressed,
    required this.child,
    this.enabled = true,
    this.pressedScale = 0.96,
    this.reduceMotion = false,
    this.surfaceBuilder,
  });

  final bool pressed;
  final bool enabled;
  final double pressedScale;
  final bool reduceMotion;
  final Widget child;
  final Widget Function(BuildContext, double, Widget)? surfaceBuilder;

  @override
  State<AppPressMotion> createState() => _AppPressMotionState();
}

class _AppPressMotionState extends State<AppPressMotion> {
  int? _pointer;
  Offset? _origin;
  bool _pointerPressed = false;
  bool _suppressNativePress = false;

  @override
  void didUpdateWidget(AppPressMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.pressed) _suppressNativePress = false;
    if (!widget.enabled) {
      _pointer = null;
      _origin = null;
      _pointerPressed = false;
    }
  }

  void _down(PointerDownEvent event) {
    if (_pointer != null || !widget.enabled || event.buttons != 1) return;
    setState(() {
      _pointer = event.pointer;
      _origin = event.position;
      _pointerPressed = true;
      _suppressNativePress = false;
    });
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _pointer || !_pointerPressed) return;
    if (_origin != null && (event.position - _origin!).distance > 18) {
      setState(() {
        _pointerPressed = false;
        _suppressNativePress = true;
      });
    }
  }

  void _end(PointerEvent event) {
    if (event.pointer != _pointer) return;
    setState(() {
      _pointer = null;
      _origin = null;
      _pointerPressed = false;
      _suppressNativePress = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (context.dependOnInheritedWidgetOfExactType<_PressMotionScope>() !=
        null) {
      return widget.child;
    }
    final reduced =
        widget.reduceMotion || AppInteractionMotion.reduceMotionOf(context);
    final scale =
        FocusManager.instance.highlightMode == FocusHighlightMode.touch
        ? widget.pressedScale
        : 1 - (1 - widget.pressedScale) * 0.4;
    final pressed = _pointer != null
        ? _pointerPressed
        : widget.pressed && !_suppressNativePress;
    // Observe raw events to respond before the tap recognizer's deadline. This
    // listener never claims the arena or activates the control; scroll wins as usual.
    return Listener(
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _end,
      onPointerCancel: _end,
      child: AppInteractionTransition(
        value: widget.enabled && pressed ? 1 : 0,
        reduceMotion: reduced || !widget.enabled,
        duration: pressed ? AppInteractionMotion.pressDuration : null,
        spring: AppInteractionMotion.releaseSpring,
        child: _PressMotionScope(child: widget.child),
        builder: (context, amount, child) => Transform.scale(
          key: const ValueKey('app_press_scale'),
          scale: reduced || !widget.enabled
              ? 1
              : 1 - (1 - scale) * amount.clamp(-0.16, 1),
          transformHitTests: false,
          child:
              widget.surfaceBuilder?.call(
                context,
                amount.clamp(0, 1),
                child!,
              ) ??
              child,
        ),
      ),
    );
  }
}
