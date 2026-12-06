import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/theme/app_motion.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';

Widget _app({
  required Brightness brightness,
  bool highContrast = false,
  bool disableAnimations = false,
  required Widget child,
}) => MaterialApp(
  theme: brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light(),
  builder: (context, navigator) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      // Deliberately disagree with the app appearance. The glass must follow
      // the active Material theme, including routes and overlays.
      platformBrightness: brightness == Brightness.dark
          ? Brightness.light
          : Brightness.dark,
      highContrast: highContrast,
    ),
    child: AppMotion(
      disabled: disableAnimations,
      child: AppGlassTheme(child: navigator!),
    ),
  ),
  home: child,
);

void main() {
  testWidgets('glass appearance follows the app instead of system brightness', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      late Brightness actual;
      late glass.GlassStyle style;
      await tester.pumpWidget(
        _app(
          brightness: brightness,
          child: Builder(
            builder: (context) {
              actual = glass.GlassTheme.brightnessOf(context);
              style = glass.GlassThemeData.of(context).style;
              return const Scaffold(body: Text('Media workspace'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(actual, brightness);
      expect(style, glass.GlassStyle.ios27);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('glass overlays inherit reduced motion and high contrast', (
    tester,
  ) async {
    glass.GlassAccessibilityData? overlayAccessibility;
    Brightness? overlayBrightness;
    await tester.pumpWidget(
      _app(
        brightness: Brightness.dark,
        highContrast: true,
        disableAnimations: true,
        child: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) {
                  overlayAccessibility = glass.GlassAccessibilityData.of(
                    context,
                  );
                  overlayBrightness = glass.GlassTheme.brightnessOf(context);
                  return const AlertDialog(content: Text('Ready to export'));
                },
              ),
              child: const Text('Export'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect(overlayAccessibility!.reduceMotion, isTrue);
    expect(overlayAccessibility!.reduceTransparency, isTrue);
    expect(overlayBrightness, Brightness.dark);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('theme rebuild preserves the navigator and in-progress input', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final navigator = GlobalKey<NavigatorState>();
    Widget host(Brightness brightness) => MaterialApp(
      navigatorKey: navigator,
      theme: brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light(),
      builder: (context, child) => AppGlassTheme(child: child!),
      home: Scaffold(body: TextField(controller: controller)),
    );
    await tester.pumpWidget(host(Brightness.light));
    await tester.enterText(find.byType(TextField), 'source.mov');
    final original = navigator.currentState;
    await tester.pumpWidget(host(Brightness.dark));
    await tester.pumpAndSettle();
    expect(navigator.currentState, same(original));
    expect(controller.text, 'source.mov');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
