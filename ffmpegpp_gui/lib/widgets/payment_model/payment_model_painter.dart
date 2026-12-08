import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'payment_glb.dart';

/// Paints a bounded, static projection using Flutter's accelerated Canvas.
/// No platform view, browser or external 3D renderer is used.
class PaymentModelPainter extends CustomPainter {
  const PaymentModelPainter({
    required this.model,
    required this.yaw,
    required this.pitch,
    required this.zoom,
  });

  final PaymentModel model;
  final double yaw;
  final double pitch;
  final double zoom;

  @override
  void paint(Canvas canvas, Size size) {
    if (model.isDisposed || size.isEmpty) return;
    final projection = model.project(
      width: size.width,
      height: size.height,
      yaw: yaw,
      pitch: pitch,
      zoom: zoom,
    );
    if (projection.batches.isEmpty) return;

    canvas.save();
    try {
      canvas.clipRect(Offset.zero & size);
      for (final batch in projection.batches) {
        if (batch.positions.isEmpty) continue;
        final vertices = ui.Vertices.raw(
          ui.VertexMode.triangles,
          batch.positions,
          textureCoordinates: batch.textureCoordinates,
          colors: batch.colors,
        );
        final paint = Paint()
          ..color = const ui.Color(0xffffffff)
          ..isAntiAlias = true
          ..filterQuality = FilterQuality.medium;
        ui.ImageShader? shader;
        try {
          final image = batch.texture;
          if (image != null) {
            shader = ui.ImageShader(
              image,
              batch.tileModeS,
              batch.tileModeT,
              Float64List.fromList(const <double>[
                1,
                0,
                0,
                0,
                0,
                1,
                0,
                0,
                0,
                0,
                1,
                0,
                0,
                0,
                0,
                1,
              ]),
            );
            paint.shader = shader;
          }
          // Shader is source and vertex color is destination: modulate keeps
          // QR texels while tinting by baseColor. White paint leaves the
          // untextured metal's shaded vertex colors unchanged.
          canvas.drawVertices(vertices, ui.BlendMode.modulate, paint);
        } finally {
          paint.shader = null;
          shader?.dispose();
          vertices.dispose();
        }
      }
    } finally {
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant PaymentModelPainter oldDelegate) =>
      !identical(model, oldDelegate.model) ||
      yaw != oldDelegate.yaw ||
      pitch != oldDelegate.pitch ||
      zoom != oldDelegate.zoom;
}
