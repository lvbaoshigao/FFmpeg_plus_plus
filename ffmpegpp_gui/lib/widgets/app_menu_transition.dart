import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Motion belongs to the transient menu, independently of page/control tokens.
abstract final class AppMenuMotion {
  static const openDuration = Duration(milliseconds: 180);
  static const closeDuration = Duration(milliseconds: 130);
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

/// Shares only foreground visibility with a menu panel. The glass itself must
/// remain outside this opacity layer so it samples the live page.
class AppMenuRevealScope extends InheritedWidget {
  const AppMenuRevealScope({
    super.key,
    required this.contentOpacity,
    this.time = 1,
    this.sourceRectForSize,
    required super.child,
  });

  final double contentOpacity;
  final double time;

  /// Source in the final panel's local coordinates, resolved after layout.
  final Rect Function(Size targetSize)? sourceRectForSize;

  static AppMenuRevealScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppMenuRevealScope>();

  static double contentOpacityOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<AppMenuRevealScope>()
          ?.contentOpacity ??
      1;

  @override
  bool updateShouldNotify(AppMenuRevealScope oldWidget) =>
      contentOpacity != oldWidget.contentOpacity ||
      time != oldWidget.time ||
      sourceRectForSize != oldWidget.sourceRectForSize;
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
    this.sourceRect,
    this.sourceRectForSize,
  }) : super(listenable: animation);

  Animation<double> get animation => listenable as Animation<double>;
  final Alignment alignment;
  final Widget child;
  final bool reduceMotion;

  /// Routes resolve their touch anchor from the laid-out panel, including flips.
  final Alignment Function(Size size)? alignmentForSize;

  /// Actual trigger bounds relative to the final panel, used only to choose the
  /// reveal anchor. The material keeps its resting size throughout the reveal.
  final Rect? sourceRect;
  final Rect Function(Size targetSize)? sourceRectForSize;

  @override
  Widget build(BuildContext context) {
    final box = context.findRenderObject();
    final resolvedAlignment =
        alignmentForSize != null && box is RenderBox && box.hasSize
        ? alignmentForSize!(box.size)
        : alignment;
    final time = (reduceMotion || MediaQuery.disableAnimationsOf(context))
        ? 1.0
        : animation.value.clamp(0.0, 1.0);
    final resolveSource =
        sourceRectForSize ??
        (sourceRect == null ? null : (Size _) => sourceRect!);
    if (resolveSource != null) {
      // The material keeps its final sampling bounds while its edge reveals.
      return Transform(
        key: const ValueKey('app-menu-transform'),
        transform: Matrix4.identity(),
        child: AppMenuRevealScope(
          time: time,
          sourceRectForSize: resolveSource,
          contentOpacity: Curves.easeOut.transform(
            (time / 0.4).clamp(0.0, 1.0),
          ),
          child: child,
        ),
      );
    }
    final progress = AppMenuMotion.curve.transform(time);
    return Transform(
      key: const ValueKey('app-menu-transform'),
      alignment: resolvedAlignment,
      transform: Matrix4.diagonal3Values(
        0.96 + 0.04 * progress,
        0.96 + 0.04 * progress,
        1,
      ),
      child: ClipPath(
        key: const ValueKey('app-menu-reveal'),
        clipper: _MenuRevealClipper(time, progress, resolvedAlignment),
        child: AppMenuRevealScope(
          // Labels arrive with the panel instead of following an empty shape.
          contentOpacity: Curves.easeOut.transform(
            (time / 0.4).clamp(0.0, 1.0),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// The source bounds transformed into a render ancestor's local coordinates.
/// This strips transforms shared by the source and target (for example a scaled
/// card) while retaining transforms between the icon and its trigger.
Rect? appMenuRectInAncestorOf(
  BuildContext? sourceContext,
  BuildContext? ancestorContext,
) {
  final source = sourceContext?.findRenderObject();
  final ancestor = ancestorContext?.findRenderObject();
  if (source is! RenderBox ||
      ancestor is! RenderBox ||
      !source.hasSize ||
      !ancestor.hasSize) {
    return null;
  }
  return MatrixUtils.transformRect(
    source.getTransformTo(ancestor),
    Offset.zero & source.size,
  );
}

/// Measured painted bounds, including press transforms and nested navigators.
Rect? appMenuGlobalRectOf(BuildContext? context) {
  final box = context?.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

class _MenuRevealClipper extends CustomClipper<Path> {
  const _MenuRevealClipper(this.time, this.progress, this.alignment);
  final double time;
  final double progress;
  final Alignment alignment;

  @override
  Path getClip(Size size) {
    if (time <= 0 || size.isEmpty) return Path();
    if (time >= 1) {
      // Preserve the resting platter's shadow without clipping its labels.
      return Path()..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).inflate(32),
          const Radius.circular(52),
        ),
      );
    }
    // A single rounded panel reveals in place; no detached seed or bridge.
    final horizontal = ((alignment.x + 1) / 2).clamp(0.0, 1.0);
    final vertical = ((alignment.y + 1) / 2).clamp(0.0, 1.0);
    final width = size.width * (0.96 + 0.04 * progress);
    final height = size.height * (0.92 + 0.08 * progress);
    return Path()..addRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          (size.width - width) * horizontal,
          (size.height - height) * vertical,
          width,
          height,
        ),
        const Radius.circular(20),
      ),
    );
  }

  @override
  bool shouldReclip(_MenuRevealClipper oldClipper) =>
      oldClipper.time != time ||
      oldClipper.progress != progress ||
      oldClipper.alignment != alignment;
}
