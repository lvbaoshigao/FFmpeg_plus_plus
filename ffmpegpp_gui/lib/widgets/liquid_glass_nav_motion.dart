import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_tab_bar/liquid_glass_tab_bar.dart'
    show GlassBackdropLens;

/// Paint-only motion for the existing tab bar. Selection remains parent-owned.
/// Retargeting starts from both the current displacement and current velocity.
class GlassNavMotion extends ChangeNotifier {
  GlassNavMotion({required TickerProvider vsync, required int selectedIndex})
    : _selected = selectedIndex.toDouble(),
      _position = AnimationController.unbounded(
        vsync: vsync,
        value: selectedIndex.toDouble(),
      ),
      _pressure = AnimationController.unbounded(vsync: vsync) {
    _position.addListener(notifyListeners);
    _pressure.addListener(notifyListeners);
  }

  static const _slideSpring = SpringDescription(
    mass: 1,
    stiffness: 700,
    damping: 42,
  );
  static const _pressSpring = SpringDescription(
    mass: 1,
    stiffness: 430,
    damping: 30,
  );
  static const _tolerance = Tolerance(distance: 0.00001, velocity: 0.0001);

  final AnimationController _position;
  final AnimationController _pressure;
  double _selected;
  double _positionTarget = double.nan;
  double _pressureTarget = 0;
  double _fingerY = 0.5;
  int? _pointer;
  bool _enabled = true;

  double get position => _position.value;
  double get pressure => _pressure.value.clamp(0.0, 1.08);
  double get fingerY => _fingerY;
  double get speed => _position.velocity.abs();
  bool get pressed => _pointer != null;
  bool get enabled => _enabled;

  void configure({required bool enabled, required int selectedIndex}) {
    _selected = selectedIndex.toDouble();
    if (_enabled == enabled) return;
    _enabled = enabled;
    if (!enabled) {
      _pointer = null;
      _pressureTarget = 0;
      _positionTarget = _selected;
      _pressure.value = 0;
      _position.value = _selected;
    }
  }

  void select(int index) {
    _selected = index.toDouble();
    if (!pressed) _slideTo(_selected);
  }

  void press(int pointer, double slot, double y, {double force = 1}) {
    if (!_enabled || _pointer != null) return;
    _pointer = pointer;
    _fingerY = y.clamp(0.0, 1.0);
    _slideTo(slot);
    _pressTo(force.clamp(0.65, 1.0));
  }

  void move(int pointer, double slot, double y, {double force = 1}) {
    if (_pointer != pointer || !_enabled) return;
    final nextY = y.clamp(0.0, 1.0);
    final verticalMove = nextY != _fingerY;
    _fingerY = nextY;
    _slideTo(slot);
    _pressTo(force.clamp(0.65, 1.0));
    if (verticalMove) notifyListeners();
  }

  /// Align the optical preview with the existing gesture recognizer's target.
  void follow(double slot) {
    if (_enabled && pressed) _slideTo(slot);
  }

  void release(int pointer) {
    if (_pointer != pointer) return;
    settle();
  }

  void settle() {
    _pointer = null;
    _pressTo(0);
    _slideTo(_selected);
  }

  void _slideTo(double target) {
    if (!_enabled) {
      _positionTarget = target;
      _position.value = target;
      return;
    }
    if (_positionTarget == target && _position.isAnimating) return;
    _positionTarget = target;
    _spring(_position, target, _slideSpring);
  }

  void _pressTo(double target) {
    if (!_enabled) target = 0;
    if (_pressureTarget == target &&
        (_pressure.isAnimating || (_pressure.value - target).abs() < 0.00001)) {
      return;
    }
    _pressureTarget = target;
    _spring(_pressure, target, _pressSpring);
  }

  void _spring(
    AnimationController controller,
    double target,
    SpringDescription description,
  ) {
    final velocity = controller.velocity;
    final value = controller.value;
    if ((value - target).abs() < 0.00001 && velocity.abs() < 0.0001) {
      controller.value = target;
      return;
    }
    controller.animateWith(
      SpringSimulation(
        description,
        value,
        target,
        velocity,
        tolerance: _tolerance,
      ),
    );
  }

  @override
  void dispose() {
    // A pointer route can outlive its removed render object until pointer-up.
    // Ignore that final move/up/cancel before releasing the animation tickers.
    _enabled = false;
    _pointer = null;
    _position.removeListener(notifyListeners);
    _pressure.removeListener(notifyListeners);
    _position.dispose();
    _pressure.dispose();
    super.dispose();
  }
}

/// Adapts the shared convex backdrop optics to the existing tab motion.
/// Skia uses a seamless affine lens; supported Impeller adds curved edge optics.
class GlassNavLens extends StatelessWidget {
  const GlassNavLens({
    super.key,
    required this.motion,
    required this.itemCount,
    required this.contentInsets,
    required this.rtl,
  });

  final GlassNavMotion motion;
  final int itemCount;
  final EdgeInsets contentInsets;
  final bool rtl;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => AnimatedBuilder(
      animation: motion,
      builder: (context, _) {
        final p = motion.pressure;
        if (!motion.enabled || p < 0.0005) return const SizedBox.expand();
        final contentWidth = bounds.maxWidth - contentInsets.horizontal;
        final contentHeight = bounds.maxHeight - contentInsets.vertical;
        if (contentWidth <= 0 || contentHeight <= 0) {
          return const SizedBox.expand();
        }
        final slot = motion.position.clamp(0.0, itemCount - 1.0);
        final physicalSlot = rtl ? itemCount - 1 - slot : slot;
        final focus = Offset(
          contentInsets.left + (physicalSlot + 0.5) * contentWidth / itemCount,
          contentInsets.top + motion.fingerY * contentHeight,
        );
        final width = math.min(
          bounds.maxWidth,
          contentWidth / itemCount * (1.12 + 0.04 * p),
        );
        final height = math.min(
          bounds.maxHeight,
          contentHeight * (0.98 + 0.06 * p),
        );
        final center = Offset(
          focus.dx.clamp(width / 2, bounds.maxWidth - width / 2),
          focus.dy.clamp(height / 2, bounds.maxHeight - height / 2),
        );
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: center.dx - width / 2,
              top: center.dy - height / 2,
              width: width,
              height: height,
              child: GlassBackdropLens(
                magnifierKey: const ValueKey('app-tab-backdrop-lens'),
                size: Size(width, height),
                focus: focus - center + Offset(width / 2, height / 2),
                activation: p,
              ),
            ),
          ],
        );
      },
    ),
  );
}
