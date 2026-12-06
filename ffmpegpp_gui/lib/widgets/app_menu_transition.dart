import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Motion belongs to the transient menu, independently of page/control tokens.
abstract final class AppMenuMotion {
  static const openDuration = Duration(milliseconds: 300);
  static const closeDuration = Duration(milliseconds: 200);
  static const selectionDuration = Duration(milliseconds: 120);
  static const curve = _MenuSpringCurve();
}

/// A critically damped spring, normalized at its resting frame. The same mapping
/// in either direction keeps a reversal at its current geometry without a jump.
class _MenuSpringCurve extends Curve {
  const _MenuSpringCurve();

  @override
  double transformInternal(double t) {
    const response = 8.0;
    final end = 1 - (1 + response) * math.exp(-response);
    return (1 - (1 + response * t) * math.exp(-response * t)) / end;
  }
}

/// Anchored reveal for both popup routes and overlay portals. No opacity/saveLayer
/// surrounds the glass: its backdrop remains live throughout opening and closing.
class AppMenuTransition extends AnimatedWidget {
  const AppMenuTransition({
    super.key,
    required Animation<double> animation,
    required this.alignment,
    required this.child,
    this.reduceMotion = false,
    this.alignmentForSize,
  }) : super(listenable: animation);

  Animation<double> get animation => listenable as Animation<double>;
  final Alignment alignment;
  final Widget child;
  final bool reduceMotion;

  /// Routes resolve their touch anchor from the laid-out panel, including flips.
  final Alignment Function(Size size)? alignmentForSize;

  @override
  Widget build(BuildContext context) {
    final box = context.findRenderObject();
    final resolvedAlignment =
        alignmentForSize != null && box is RenderBox && box.hasSize
        ? alignmentForSize!(box.size)
        : alignment;
    final progress = (reduceMotion || MediaQuery.disableAnimationsOf(context))
        ? 1.0
        : AppMenuMotion.curve.transform(animation.value.clamp(0.0, 1.0));
    return Transform(
      key: const ValueKey('app-menu-transform'),
      alignment: resolvedAlignment,
      transform: Matrix4.diagonal3Values(
        0.94 + 0.06 * progress,
        0.90 + 0.10 * progress,
        1,
      ),
      child: ClipPath(
        key: const ValueKey('app-menu-reveal'),
        clipper: _MenuRevealClipper(progress, resolvedAlignment),
        child: child,
      ),
    );
  }
}

class _MenuRevealClipper extends CustomClipper<Path> {
  const _MenuRevealClipper(this.progress, this.alignment);
  final double progress;
  final Alignment alignment;

  @override
  Path getClip(Size size) {
    if (progress == 0) return Path();
    // The expanding clip reveals stable text rather than stretching glyphs.
    // Its final outer margin preserves the platter's natural drop shadow.
    final shadow = 32 * progress;
    final width = size.width * (0.88 + 0.12 * progress);
    final height = size.height * progress;
    final origin = alignment.alongOffset(
      Offset(size.width - width, size.height - height),
    );
    return Path()..addRRect(
      RRect.fromRectAndRadius(
        (origin & Size(width, height)).inflate(shadow),
        Radius.circular(20 + shadow),
      ),
    );
  }

  @override
  bool shouldReclip(_MenuRevealClipper oldClipper) =>
      oldClipper.progress != progress || oldClipper.alignment != alignment;
}
