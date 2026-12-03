import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/widgets/app_slider.dart';
import 'package:ffmpegpp_gui/widgets/polygon_morph_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(Widget child, {bool reduceMotion = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  for (final size in [16.0, 20.0, 24.0, 36.0]) {
    testWidgets('waiting feedback fits existing $size pixel constraints', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          SizedBox.square(
            dimension: size,
            child: const AppCircularProgressIndicator(
              strokeWidth: 2,
              color: Colors.red,
              semanticsLabel: 'Waiting for result',
            ),
          ),
        ),
      );
      final loader = tester.widget<PolygonMorphLoader>(
        find.byType(PolygonMorphLoader),
      );
      expect(loader.hollow, isFalse);
      expect(loader.color, Colors.red);
      expect(
        tester.getSize(find.byType(PolygonMorphLoader)),
        Size.square(size),
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'unconstrained waiting feedback retains the usual indicator size',
    (tester) async {
      await tester.pumpWidget(_host(const AppCircularProgressIndicator()));
      expect(
        tester.getSize(find.byType(PolygonMorphLoader)),
        const Size.square(36),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'reduced motion stays static with loading semantics and no percent',
    (tester) async {
      await tester.pumpWidget(
        _host(
          const AppCircularProgressIndicator(
            semanticsLabel: 'Waiting for result',
          ),
          reduceMotion: true,
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      expect(tester.binding.transientCallbackCount, 0);
      final data = tester
          .getSemantics(find.bySemanticsLabel('Waiting for result'))
          .getSemanticsData();
      expect(data.role, ui.SemanticsRole.loadingSpinner);
      expect(data.value, isEmpty);
      await tester.pumpWidget(
        _host(
          const AppCircularProgressIndicator(
            semanticsLabel: 'Waiting for result',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('quantified progress retains its bar and percentage', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const SizedBox(
          width: 240,
          child: AppProgressBar(
            value: 0.42,
            backgroundColor: Colors.black,
            semanticsLabel: 'Download progress',
          ),
        ),
        reduceMotion: true,
      ),
    );
    expect(find.byType(PolygonMorphLoader), findsNothing);
    final data = tester
        .getSemantics(find.bySemanticsLabel('Download progress'))
        .getSemanticsData();
    expect(data.value, '42%');
    expect(data.role, ui.SemanticsRole.none);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });
}
