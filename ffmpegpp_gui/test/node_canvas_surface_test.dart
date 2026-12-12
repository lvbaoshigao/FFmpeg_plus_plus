import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/node_canvas_surface.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Future<Color> _bodyPixel(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('surface-capture')),
  );
  final image = (await tester.runAsync(() => boundary.toImage(pixelRatio: 1)))!;
  addTearDown(image.dispose);
  final rgba = (await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
  ))!;
  final offset = ((image.height - 8) * image.width + image.width ~/ 2) * 4;
  return Color.fromARGB(
    rgba.getUint8(offset + 3),
    rgba.getUint8(offset),
    rgba.getUint8(offset + 1),
    rgba.getUint8(offset + 2),
  );
}

double _contrast(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  return l1 > l2 ? (l1 + 0.05) / (l2 + 0.05) : (l2 + 0.05) / (l1 + 0.05);
}

class _AppearanceState extends AppState {
  void setAppearance(CardMaterial material, double opacity) {
    config.cardMaterial = material;
    config.cardOpacity = opacity;
    notifyListeners();
  }
}

Future<void> _mountSurface(
  WidgetTester tester,
  _AppearanceState state, {
  Brightness brightness = Brightness.dark,
  bool highContrast = false,
  bool reduceTransparency = false,
  bool selected = false,
  int? customColor,
}) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: brightness == Brightness.dark
            ? AppTheme.dark()
            : AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(highContrast: highContrast),
          child: glass.GlassAccessibilityScope(
            reduceMotion: true,
            reduceTransparency: reduceTransparency,
            child: child!,
          ),
        ),
        home: Center(
          child: RepaintBoundary(
            key: const ValueKey('surface-capture'),
            child: NodeCanvasSurface(
              width: 180,
              height: 64,
              // Legacy translucent colors must become opaque as well.
              defaultColor: const Color(0x8065758B),
              customColor: customColor,
              selected: selected,
              child: const Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.movie, size: 16, key: ValueKey('node-icon')),
                    Text(
                      'Node',
                      key: ValueKey('live-node-content'),
                      style: TextStyle(fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'node color ignores live material and opacity in ${brightness.name}',
      (tester) async {
        final state = _AppearanceState();
        addTearDown(state.dispose);
        await _mountSurface(tester, state, brightness: brightness);
        final content = find
            .byKey(const ValueKey('live-node-content'))
            .evaluate()
            .single;
        for (final material in CardMaterial.values) {
          for (final opacity in [0.0, 0.4, 1.0, double.nan]) {
            state.setAppearance(material, opacity);
            await tester.pump();
            expect(
              await _bodyPixel(tester),
              const Color(0xFF65758B),
              reason: 'Node color under ${material.name} at opacity $opacity',
            );
            expect(
              find.byKey(const ValueKey('live-node-content')).evaluate().single,
              same(content),
            );
          }
        }
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(ImageFiltered), findsNothing);
        expect(find.byType(ShaderMask), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'custom colors and selection stay legible in ${brightness.name}',
      (tester) async {
        final state = _AppearanceState();
        addTearDown(state.dispose);
        state.setAppearance(CardMaterial.transparentLiquidGlass, 0);
        for (final custom in [0x00FFFFFF, 0x80000000, 0xFF10B981, 0xFF3B82F6]) {
          Size? size;
          for (final selected in [false, true]) {
            await _mountSurface(
              tester,
              state,
              brightness: brightness,
              customColor: custom,
              selected: selected,
            );
            final fill = await _bodyPixel(tester);
            expect(fill, Color(custom).withAlpha(255));
            final textContext = tester.element(
              find.byKey(const ValueKey('live-node-content')),
            );
            expect(
              _contrast(DefaultTextStyle.of(textContext).style.color!, fill),
              greaterThanOrEqualTo(4.5),
            );
            final iconContext = tester.element(
              find.byKey(const ValueKey('node-icon')),
            );
            expect(
              _contrast(IconTheme.of(iconContext).color!, fill),
              greaterThanOrEqualTo(4.5),
            );
            final face = find.byType(NodeCanvasSurface);
            final decoration =
                tester
                        .widget<Container>(
                          find
                              .descendant(
                                of: face,
                                matching: find.byType(Container),
                              )
                              .first,
                        )
                        .decoration!
                    as BoxDecoration;
            final border = decoration.border! as Border;
            expect(border.top.width, selected ? 2 : 1);
            if (selected) {
              expect(
                _contrast(border.top.color, fill),
                greaterThanOrEqualTo(3),
              );
            }
            size ??= tester.getSize(face);
            expect(tester.getSize(face), size);
          }
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final highContrast in [false, true]) {
    testWidgets(
      'accessible nodes preserve opaque type and custom colors with highContrast=$highContrast',
      (tester) async {
        final state = _AppearanceState();
        addTearDown(state.dispose);
        state.config.cardMaterial = CardMaterial.transparentLiquidGlass;
        await _mountSurface(
          tester,
          state,
          highContrast: highContrast,
          reduceTransparency: !highContrast,
        );
        expect(await _bodyPixel(tester), const Color(0xFF65758B));
        await _mountSurface(
          tester,
          state,
          highContrast: highContrast,
          reduceTransparency: !highContrast,
          customColor: 0x803B82F6,
        );
        expect(await _bodyPixel(tester), const Color(0xFF3B82F6));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
