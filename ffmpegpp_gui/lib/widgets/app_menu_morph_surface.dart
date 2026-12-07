import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'app_menu_transition.dart';

/// Geometry in the final panel's coordinate system. Source bounds may lie
/// outside it; no final-panel clip is allowed to truncate the growing material.
@immutable
class AppMenuMorphGeometry {
  const AppMenuMorphGeometry({
    required this.path,
    required this.sourceRect,
    required this.bodyRect,
    required this.materialBounds,
    required this.growth,
  });

  final Path path;
  final Rect sourceRect;
  final Rect bodyRect;
  final Rect materialBounds;
  final double growth;

  static AppMenuMorphGeometry at({
    required Size targetSize,
    required Rect sourceRect,
    required double time,
    required double radius,
  }) {
    final t = time.clamp(0.0, 1.0).toDouble();
    final target = Offset.zero & targetSize;
    final source = sourceRect.isEmpty
        ? Rect.fromCenter(center: sourceRect.center, width: 16, height: 16)
        : sourceRect;
    final growth = AppMenuMotion.curve.transform(t);
    if (t >= 1) {
      final path = RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(radius),
      ).getOuterPath(target);
      return AppMenuMorphGeometry(
        path: path,
        sourceRect: source,
        bodyRect: target,
        materialBounds: target,
        growth: 1,
      );
    }
    final arrival =
        0.014 * math.sin(math.pi * ((t - 0.5) / 0.5).clamp(0.0, 1.0));
    var body = Rect.lerp(source, target, growth)!;
    body = body.inflate(math.min(target.width, target.height) * arrival / 2);
    final bodyRadius =
        (source.shortestSide / 2) * (1 - growth) + radius * growth;
    var path = Path()
      ..addRRect(RRect.fromRectAndRadius(body, Radius.circular(bodyRadius)));

    // The source stays pinned to the actual icon until the connecting neck
    // pinches off, then shrinks into it. Reversing time follows the same path.
    final sourceScale = 1 - ((t - 0.48) / 0.22).clamp(0.0, 1.0);
    final seed = Rect.fromCenter(
      center: source.center,
      width: source.width * sourceScale,
      height: source.height * sourceScale,
    );
    if (sourceScale > 0) {
      final seedPath = Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            seed,
            Radius.circular(math.min(6.0, seed.shortestSide / 2)),
          ),
        );
      path = Path.combine(PathOperation.union, path, seedPath);
      final delta = body.center - source.center;
      final distance = delta.distance;
      if (t < 0.48 && distance > 0.01) {
        final axis = delta / distance;
        final normal = Offset(-axis.dy, axis.dx);
        final sourceHalf = math.min(source.shortestSide * 0.42, 12.0);
        final bodyHalf = math.min(body.shortestSide * 0.30, 28.0);
        final pinch =
            1 - Curves.easeInOut.transform(((t - 0.20) / 0.28).clamp(0.0, 1.0));
        final neck = sourceHalf * pinch;
        final middle = Offset.lerp(source.center, body.center, 0.52)!;
        final bridge = Path()
          ..moveTo(
            (source.center - normal * sourceHalf).dx,
            (source.center - normal * sourceHalf).dy,
          )
          ..cubicTo(
            (source.center + axis * distance * 0.35 - normal * neck).dx,
            (source.center + axis * distance * 0.35 - normal * neck).dy,
            (middle - normal * neck).dx,
            (middle - normal * neck).dy,
            (body.center - normal * bodyHalf).dx,
            (body.center - normal * bodyHalf).dy,
          )
          ..lineTo(
            (body.center + normal * bodyHalf).dx,
            (body.center + normal * bodyHalf).dy,
          )
          ..cubicTo(
            (middle + normal * neck).dx,
            (middle + normal * neck).dy,
            (source.center + axis * distance * 0.35 + normal * neck).dx,
            (source.center + axis * distance * 0.35 + normal * neck).dy,
            (source.center + normal * sourceHalf).dx,
            (source.center + normal * sourceHalf).dy,
          )
          ..close();
        path = Path.combine(PathOperation.union, path, bridge);
      }
    }
    // Keep the renderer's own rounded clip outside this contour while budding.
    // At rest it returns to the exact ordinary platter bounds and optics.
    final margin = radius * 2 * (1 - ((t - 0.70) / 0.30).clamp(0.0, 1.0));
    return AppMenuMorphGeometry(
      path: path,
      sourceRect: source,
      bodyRect: body,
      materialBounds: path.getBounds().inflate(margin),
      growth: growth,
    );
  }
}

/// A two-child surface: live backdrop material can paint across source and panel
/// bounds; stable foreground lays out at the final size and never gets stretched.
class AppMenuMorphSurface extends MultiChildRenderObjectWidget {
  AppMenuMorphSurface({
    super.key,
    required Widget surface,
    required Widget child,
    required this.time,
    required this.sourceRectForSize,
    required this.radius,
    required this.border,
    required this.shadowColor,
  }) : super(children: [surface, child]);

  final double time;
  final Rect Function(Size targetSize) sourceRectForSize;
  final double radius;
  final BorderSide border;
  final Color shadowColor;

  @override
  RenderAppMenuMorphSurface createRenderObject(BuildContext context) =>
      RenderAppMenuMorphSurface(
        time: time,
        sourceRectForSize: sourceRectForSize,
        radius: radius,
        border: border,
        shadowColor: shadowColor,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderAppMenuMorphSurface renderObject,
  ) {
    renderObject.update(
      time: time,
      sourceRectForSize: sourceRectForSize,
      radius: radius,
      border: border,
      shadowColor: shadowColor,
    );
  }
}

class _MenuMorphParentData extends ContainerBoxParentData<RenderBox> {}

class RenderAppMenuMorphSurface extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _MenuMorphParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _MenuMorphParentData> {
  RenderAppMenuMorphSurface({
    required double time,
    required Rect Function(Size) sourceRectForSize,
    required double radius,
    required BorderSide border,
    required Color shadowColor,
  }) : _time = time,
       _sourceRectForSize = sourceRectForSize,
       _radius = radius,
       _border = border,
       _shadowColor = shadowColor;

  double _time;
  Rect Function(Size) _sourceRectForSize;
  double _radius;
  BorderSide _border;
  Color _shadowColor;
  late AppMenuMorphGeometry geometry;

  void update({
    required double time,
    required Rect Function(Size) sourceRectForSize,
    required double radius,
    required BorderSide border,
    required Color shadowColor,
  }) {
    _time = time;
    _sourceRectForSize = sourceRectForSize;
    _radius = radius;
    _border = border;
    _shadowColor = shadowColor;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _MenuMorphParentData)
      child.parentData = _MenuMorphParentData();
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(lastChild?.getDryLayout(constraints) ?? Size.zero);
  @override
  double computeMinIntrinsicWidth(double height) =>
      lastChild?.getMinIntrinsicWidth(height) ?? 0;
  @override
  double computeMaxIntrinsicWidth(double height) =>
      lastChild?.getMaxIntrinsicWidth(height) ?? 0;
  @override
  double computeMinIntrinsicHeight(double width) =>
      lastChild?.getMinIntrinsicHeight(width) ?? 0;
  @override
  double computeMaxIntrinsicHeight(double width) =>
      lastChild?.getMaxIntrinsicHeight(width) ?? 0;

  @override
  void performLayout() {
    final foreground = lastChild!;
    final material = firstChild!;
    foreground.layout(constraints, parentUsesSize: true);
    size = constraints.constrain(foreground.size);
    geometry = AppMenuMorphGeometry.at(
      targetSize: size,
      sourceRect: _sourceRectForSize(size),
      time: _time,
      radius: _radius,
    );
    material.layout(BoxConstraints.tight(geometry.materialBounds.size));
    (material.parentData! as _MenuMorphParentData).offset =
        geometry.materialBounds.topLeft;
    (foreground.parentData! as _MenuMorphParentData).offset = Offset.zero;
  }

  @override
  Rect get paintBounds => hasSize
      ? geometry.path
            .getBounds()
            .inflate(32)
            .expandToInclude(Offset.zero & size)
      : Rect.zero;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      lastChild!.hitTest(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) {
    final path = geometry.path;
    final shadow = Paint()
      ..color = _shadowColor.withValues(
        alpha: _shadowColor.a * (0.35 + 0.65 * geometry.growth),
      )
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
    context.canvas.drawPath(path.shift(offset + const Offset(0, 8)), shadow);
    context.pushClipPath(
      needsCompositing,
      offset,
      geometry.materialBounds,
      path,
      (context, offset) => context.paintChild(
        firstChild!,
        offset + geometry.materialBounds.topLeft,
      ),
      clipBehavior: Clip.antiAlias,
    );
    if (_border.style != BorderStyle.none && _border.width > 0) {
      context.canvas.drawPath(
        path.shift(offset),
        Paint()
          ..color = _border.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = _border.width,
      );
    }
    context.paintChild(lastChild!, offset);
  }
}
