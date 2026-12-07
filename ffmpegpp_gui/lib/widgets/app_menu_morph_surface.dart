import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'app_menu_transition.dart';

/// A restrained reveal in the final panel's coordinate system. External trigger
/// bounds select an anchor without extending the menu across the page.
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
    final growth = AppMenuMotion.curve.transform(t);
    // A short reveal stays inside the final panel. Pinning a second lobe to an
    // external trigger created a dark connecting neck and changed the backdrop
    // texture bounds on every frame.
    final anchor = Offset(
      sourceRect.center.dx.clamp(0.0, targetSize.width).toDouble(),
      sourceRect.center.dy.clamp(0.0, targetSize.height).toDouble(),
    );
    final scaleX = 0.96 + 0.04 * growth;
    final scaleY = 0.92 + 0.08 * growth;
    final body = Rect.fromLTWH(
      anchor.dx * (1 - scaleX),
      anchor.dy * (1 - scaleY),
      targetSize.width * scaleX,
      targetSize.height * scaleY,
    );
    final path = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(radius),
    ).getOuterPath(body);
    return AppMenuMorphGeometry(
      path: path,
      sourceRect: sourceRect,
      bodyRect: body,
      materialBounds: target,
      growth: growth,
    );
  }
}

/// A two-child surface with stable backdrop sampling and foreground layout.
/// Only the rounded edge reveals; neither the texture nor labels get stretched.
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
    if (child.parentData is! _MenuMorphParentData) {
      child.parentData = _MenuMorphParentData();
    }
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
