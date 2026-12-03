import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Waits for the admitted snapshot, not a prewarmed original-path cache entry.
Future<void> waitForAdmittedWallpaper(
  WidgetTester tester,
  String sourcePath, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < timeout) {
    await tester.runAsync(() => Future<void>.delayed(
      const Duration(milliseconds: 20),
    ));
    await tester.pump();
    final rawImages = find.descendant(
      of: find.byKey(ValueKey(sourcePath)),
      matching: find.byType(RawImage),
    );
    if (rawImages.evaluate().any(
      (element) => (element.widget as RawImage).image != null,
    )) {
      return;
    }
  }
  fail('The validated wallpaper snapshot did not finish decoding.');
}
