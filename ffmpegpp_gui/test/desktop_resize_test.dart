import 'dart:io';

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/app_slider.dart';
import 'package:ffmpegpp_gui/widgets/desktop_resize_scope.dart';
import 'package:ffmpegpp_gui/widgets/glass_panel.dart';
import 'package:ffmpegpp_gui/widgets/wallpaper_background.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Future<void> _waitForAdmittedWallpaper(WidgetTester tester) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < const Duration(seconds: 30)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    final raw = find.byType(RawImage);
    if (raw.evaluate().isNotEmpty &&
        tester.widget<RawImage>(raw).image != null) {
      return;
    }
  }
  fail('Validated wallpaper snapshot did not finish decoding.');
}

void main() {
  group('DesktopResizeScope', () {
    testWidgets(
      'explicit floating blur resumes on the same controls after resizing',
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final state = AppState();
        addTearDown(state.dispose);
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: state,
            child: const MaterialApp(
              home: DesktopResizeScope(
                child: Scaffold(
                  body: Center(
                    child: GlassPanel.floating(
                      style: 'blur',
                      child: SizedBox(
                        width: 200,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [TextField(), AppTrackGlass(height: 8)],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final field = find.byType(TextField);
        final element = tester.element(field);
        final backdrop = find.byType(BackdropFilter);
        void expectBlurEnabled(bool enabled) {
          // Only the explicitly floating panel samples the background. Input
          // tracks remain solid even inside a glass surface. Keep the filter
          // mounted while disabled so the input subtree is never replaced.
          expect(backdrop, findsOneWidget);
          expect(tester.widget<BackdropFilter>(backdrop).enabled, enabled);
          expect(
            find.descendant(
              of: find.byType(AppTrackGlass),
              matching: find.byType(BackdropFilter),
            ),
            findsNothing,
          );
        }

        expectBlurEnabled(true);
        await tester.enterText(field, 'keep me');
        final focus = tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode;
        void expectInputRetained() {
          expect(tester.element(field), same(element));
          expect(
            tester.widget<EditableText>(find.byType(EditableText)).focusNode,
            same(focus),
          );
          expect(focus.hasFocus, isTrue);
          expect(find.text('keep me'), findsOneWidget);
        }

        expectInputRetained();
        tester.view.physicalSize = const Size(900, 650);
        await tester.pump(const Duration(milliseconds: 100));
        expectBlurEnabled(false);
        expectInputRetained();
        tester.view.physicalSize = const Size(960, 720);
        await tester.pump(const Duration(milliseconds: 100));
        expectBlurEnabled(false);
        expectInputRetained();

        await tester.pump(const Duration(milliseconds: 60));
        expectBlurEnabled(true);
        expectInputRetained();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
      skip: !isDesktopPlatform,
    );

    testWidgets('should keep the decoded wallpaper through a resize burst', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final path = File('rele/icon.png').absolute.path;
      final state = AppState()..config.backgroundImage = path;
      addTearDown(state.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: state,
          child: const MaterialApp(
            home: DesktopResizeScope(
              child: WallpaperBackground(child: SizedBox.expand()),
            ),
          ),
        ),
      );
      // Admission validates and snapshots the source before creating its
      // provider. Warming the old source-path cache cannot skip that boundary.
      await _waitForAdmittedWallpaper(tester);
      final image = find.byType(Image);
      final firstProvider = tester.widget<Image>(image).image;
      await tester.pump();
      final raw = find.descendant(of: image, matching: find.byType(RawImage));
      final decoded = tester.widget<RawImage>(raw).image;
      expect(decoded, isNotNull);
      final scope = find.byType(WallpaperWindowScope);

      for (final width in [820.0, 910.0, 1020.0]) {
        tester.view.physicalSize = Size(width, 640);
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.getSize(image), Size(width, 640));
        expect(tester.widget<Image>(image).image, same(firstProvider));
        expect(tester.widget<RawImage>(raw).image, same(decoded));
        expect(
          tester.widget<WallpaperWindowScope>(scope).provider,
          same(firstProvider),
        );
      }

      await tester.pump(const Duration(milliseconds: 80));
      final newProvider = tester.widget<Image>(image).image;
      expect(newProvider, isNot(same(firstProvider)));
      expect(
        tester.widget<WallpaperWindowScope>(scope).screenSize,
        const Size(1020, 640),
      );
      expect(tester.widget<RawImage>(raw).image, isNotNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }, skip: !isDesktopPlatform);
  });
}
