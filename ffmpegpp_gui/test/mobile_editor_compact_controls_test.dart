import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

// Match material_ui's own Tooltip, including explicitly labeled actions whose
// tooltip is excluded from semantics and cannot be found by the SDK finder.
Finder _tooltip(String message) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && widget.message == message,
  description: 'material_ui Tooltip with message $message',
);

void main() {
  const controlsKey = ValueKey('editor-mobile-zoom-controls');
  const surfaceKey = ValueKey('editor-mobile-zoom-surface');
  const windowChannel = MethodChannel('window_manager');

  for (final scenario in [
    (
      name: 'narrow English',
      size: const Size(320, 700),
      safe: const EdgeInsets.only(bottom: 24),
      language: 'en',
      zoomScale: 1.0,
    ),
    (
      name: 'landscape English with cutouts',
      size: const Size(700, 320),
      safe: const EdgeInsets.fromLTRB(60, 0, 30, 24),
      language: 'en',
      zoomScale: 1.0,
    ),
    (
      name: 'narrow Chinese with smaller preference',
      size: const Size(320, 700),
      safe: EdgeInsets.zero,
      language: 'zh',
      zoomScale: 0.5,
    ),
    (
      name: 'narrow English with larger preference',
      size: const Size(320, 700),
      safe: EdgeInsets.zero,
      language: 'en',
      zoomScale: 1.6,
    ),
  ]) {
    testWidgets('compact zoom controls stay usable on ${scenario.name}', (
      tester,
    ) async {
      final previousMobile = debugIsMobilePlatformOverride;
      debugIsMobilePlatformOverride = true;
      tester.view.physicalSize = scenario.size;
      tester.view.devicePixelRatio = 1;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(windowChannel, (_) async => false);
      final state = AppState();
      state.config
        ..language = scenario.language
        ..aiEnabled = false
        ..autosaveEnabled = false
        ..nodeMiniMap = false
        ..pillStyle = 'gray'
        ..cardStyle = 'gray'
        ..editorZoomScale = scenario.zoomScale
        ..useNodeEditorLandscape = scenario.size.width > scenario.size.height;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 500));
        state.dispose();
        tester.view.reset();
        debugIsMobilePlatformOverride = previousMobile;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(windowChannel, null);
      });
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: AppTheme.dark(glassEffect: 'none'),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2),
                disableAnimations: true,
                padding: scenario.safe,
                viewPadding: scenario.safe,
              ),
              child: child!,
            ),
            home: PipelineEditorPage(
              video: VideoFile(id: 'compact-zoom', filename: 'Template'),
              onSave: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final controls = find.byKey(controlsKey);
      final surface = find.byKey(surfaceKey);
      final controlsBounds = tester.getRect(controls);
      final surfaceBounds = tester.getRect(surface);
      final expectedHeight = switch (scenario.zoomScale) {
        0.5 => 28.0,
        1.6 => 51.2,
        _ => 32.0,
      };
      expect(tester.widget<MobileGlassPill>(surface).height, expectedHeight);
      expect(surfaceBounds.height, closeTo(expectedHeight, 0.01));
      expect(surfaceBounds.height, lessThan(controlsBounds.height));
      expect(controlsBounds.left, greaterThanOrEqualTo(scenario.safe.left + 8));
      expect(
        controlsBounds.bottom,
        closeTo(scenario.size.height - scenario.safe.bottom - 6, 0.01),
      );
      expect(
        tester
            .getRect(find.byKey(const ValueKey('editor-mobile-file-info')))
            .left,
        greaterThanOrEqualTo(controlsBounds.right + 8),
      );
      final actions = find.descendant(
        of: controls,
        matching: find.byType(MobileGlassPillAction),
      );
      expect(actions, findsNWidgets(3));
      for (final element in actions.evaluate()) {
        final target = tester.getSize(find.byWidget(element.widget));
        expect(target.width, greaterThanOrEqualTo(44));
        expect(target.height, greaterThanOrEqualTo(44));
      }
      final zoomIn = _tooltip(scenario.language == 'zh' ? '放大' : 'Zoom in');
      final targetBounds = tester.getRect(zoomIn);
      // Hit above the painted plate, inside the separate full-size target.
      final hit = Offset(
        targetBounds.center.dx,
        (targetBounds.top + surfaceBounds.top) / 2,
      );
      expect(surfaceBounds.contains(hit), isFalse);
      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      final controller = viewer.transformationController!;
      final before = controller.value.getMaxScaleOnAxis();
      await tester.tapAt(hit);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.value.getMaxScaleOnAxis(), greaterThan(before));
      expect(tester.takeException(), isNull);
    });
  }
}
