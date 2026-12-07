import 'dart:math' as math;

import 'package:flutter/rendering.dart';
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

  /// Actual icon/trigger bounds relative to the final panel. Shared menu
  /// surfaces grow from this rectangle, including when it is outside the panel.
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
      // The surface owns source-to-panel geometry. Do not clip it to the final
      // panel or scale the trigger away from its measured screen coordinates.
      return Transform(
        key: const ValueKey('app-menu-transform'),
        transform: Matrix4.identity(),
        child: AppMenuRevealScope(
          time: time,
          sourceRectForSize: resolveSource,
          contentOpacity: Curves.easeOut.transform(
            ((time - 0.62) / 0.18).clamp(0.0, 1.0),
          ),
          child: child,
        ),
      );
    }
    final progress = AppMenuMotion.curve.transform(time);
    final arrival = math.sin(math.pi * ((time - 0.5) / 0.5).clamp(0.0, 1.0));
    return Transform(
      key: const ValueKey('app-menu-transform'),
      alignment: resolvedAlignment,
      transform: Matrix4.diagonal3Values(
        0.94 + 0.06 * progress + 0.012 * arrival,
        0.90 + 0.10 * progress + 0.018 * arrival,
        1,
      ),
      child: ClipPath(
        key: const ValueKey('app-menu-reveal'),
        clipper: _MenuRevealClipper(time, progress, resolvedAlignment),
        child: AppMenuRevealScope(
          // Keep complete labels out of the budding/neck phase. They appear only
          // once the material has grown wide and tall enough to hold them.
          contentOpacity: Curves.easeOut.transform(
            ((time - 0.62) / 0.18).clamp(0.0, 1.0),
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
    // One material is revealed as a seed, a connected lobe, then a separated
    // platter. Only its contour changes: glyphs and backdrop remain live, with
    // no Opacity/saveLayer and no independently tinted connecting overlay.
    final horizontal = ((alignment.x + 1) / 2).clamp(0.0, 1.0);
    // Keep the complete seed inside the resting panel's rounded material. A
    // center on y=0 would be cut in half by the panel's own corner clipping.
    final seedX = (size.width * horizontal)
        .clamp(32.0, math.max(32.0, size.width - 32))
        .toDouble();
    final seedRadius = 14 * (1 - ((time - 0.42) / 0.14).clamp(0.0, 1.0));
    final width = size.width * (0.18 + 0.82 * progress);
    final top = 52 * math.sin(math.pi * (time / 0.62).clamp(0.0, 1.0));
    final height = math.max(24.0, size.height * progress - top);
    final rect = Rect.fromLTWH(
      (size.width - width) * horizontal,
      top,
      width,
      height,
    );
    final shadow = 32 * ((time - 0.65) / 0.35).clamp(0.0, 1.0);
    final body = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          rect.inflate(shadow),
          Radius.circular(20 + shadow),
        ),
      );
    var contour = body;
    if (seedRadius > 0) {
      final seed = Path()
        ..addOval(
          Rect.fromCircle(center: Offset(seedX, 20), radius: seedRadius),
        );
      contour = Path.combine(PathOperation.union, contour, seed);
      if (time < 0.36) {
        final neck = 12 * (1 - ((time - 0.16) / 0.20).clamp(0.0, 1.0));
        final shoulder = math.min(width * 0.3, 26.0);
        final join = Offset(seedX, rect.top + math.min(18.0, height / 2));
        final waistY = (20 + seedRadius + join.dy) / 2;
        final bridge = Path()
          ..moveTo(seedX - seedRadius * 0.8, 20)
          ..cubicTo(
            seedX - seedRadius,
            waistY,
            seedX - neck,
            waistY,
            join.dx - shoulder,
            join.dy,
          )
          ..lineTo(join.dx + shoulder, join.dy)
          ..cubicTo(
            seedX + neck,
            waistY,
            seedX + seedRadius,
            waistY,
            seedX + seedRadius * 0.8,
            20,
          )
          ..close();
        contour = Path.combine(PathOperation.union, contour, bridge);
      }
    }
    if (alignment.y > 0) {
      return contour.transform(
        (Matrix4.identity()
              ..translateByDouble(0.0, size.height, 0.0, 1.0)
              ..scaleByDouble(1.0, -1.0, 1.0, 1.0))
            .storage,
      );
    }
    return contour;
  }

  @override
  bool shouldReclip(_MenuRevealClipper oldClipper) =>
      oldClipper.time != time ||
      oldClipper.progress != progress ||
      oldClipper.alignment != alignment;
}
