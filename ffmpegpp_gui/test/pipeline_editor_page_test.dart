import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_design_tokens.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/glass_panel.dart';
import 'package:ffmpegpp_gui/widgets/window_chrome.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PipelineEditorPage', () {
    const windowChannel = MethodChannel('window_manager');

    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(windowChannel, (call) async {
            if (call.method == 'isMaximized') return false;
            throw PlatformException(
              code: 'unexpected_method',
              message: call.method,
            );
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(windowChannel, null);
    });

    testWidgets(
      'opens without provider errors and keeps canvas solid as glass preferences change',
      (tester) async {
        tester.view.physicalSize = const Size(1600, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final state = AppState();
        addTearDown(state.dispose);
        state.config
          ..cardOpacity = 0.7
          ..glassBlur = 16
          ..glassClarity = 0.45;

        // Open the real template editor: its nested ValueListenableBuilder used
        // to call _glassWrap with State.context and trip provider's assertion.
        await tester.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: state,
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: PipelineEditorPage(
                video: VideoFile(id: 'glass-regression', filename: 'Template'),
                onSave: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byType(PipelineEditorPage), findsOneWidget);
        expect(find.byType(InteractiveViewer), findsOneWidget);

        // Canvas content remains opaque when floating glass preferences change.
        // Inspect the public surface and keep the actual editor/canvas mounted.
        final viewer = find.byType(InteractiveViewer);
        final pageState = tester.state(find.byType(PipelineEditorPage));
        final viewerState = tester.state(viewer);
        final canvas = find
            .ancestor(of: viewer, matching: find.byType(GlassPanel))
            .first;
        final canvasElement = tester.element(canvas);
        final surface = find
            .ancestor(of: viewer, matching: find.byType(glass.GlassContainer))
            .first;
        void expectSolidCanvas() {
          expect(
            tester.widget<GlassPanel>(canvas).surfaceStyle,
            glass.GlassSurfaceStyle.solid,
          );
          expect(
            glass.InheritedGlassSurfaceStyle.maybeOf(tester.element(viewer)),
            glass.GlassSurfaceStyle.solid,
          );
          final fill = tester.widget<glass.GlassContainer>(surface).color!;
          expect(fill, AppDesignTokens.content(Brightness.dark));
          expect(fill.a, 1);
          expect(
            find.descendant(of: canvas, matching: find.byType(BackdropFilter)),
            findsNothing,
          );
          expect(tester.element(canvas), same(canvasElement));
          expect(tester.state(viewer), same(viewerState));
          expect(
            tester.state(find.byType(PipelineEditorPage)),
            same(pageState),
          );
          expect(tester.takeException(), isNull);
        }

        expectSolidCanvas();
        // Notify through the real provider without rebuilding the test host.
        state.config.cardOpacity = 0.25;
        state.notifyListeners();
        await tester.pump();
        expectSolidCanvas();

        state.config.glassBlur = 24;
        state.notifyListeners();
        await tester.pump();
        expectSolidCanvas();

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'uses the shared WindowChrome CSD instead of its own title bar',
      (tester) async {
        tester.view.physicalSize = const Size(1600, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final state = AppState();
        addTearDown(state.dispose);

        await tester.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: state,
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: PipelineEditorPage(
                video: VideoFile(id: 'csd-regression', filename: 'Template'),
                onSave: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();

        // WindowChrome 在所有平台都包一层；非 Linux 是 no-op（系统标题栏），
        // 只有 Linux 自绘 CSD（内容整体下移 36px + 共享窗口按钮）。旧实现
        // 这里是 Stack(_buildEditorCsdTitleBar + 手工 topPad)，会出现双标题栏。
        expect(find.byType(WindowChrome), findsOneWidget);
        expect(find.byType(InteractiveViewer), findsOneWidget);
        final scaffoldRect = tester.getRect(find.byType(Scaffold));
        if (usesWindowChrome) {
          expect(find.byType(WindowChromeBar), findsOneWidget);
          final chromeRect = tester.getRect(find.byType(WindowChromeBar));
          expect(chromeRect.height, kWindowChromeHeight);
          // 内容整体从标题栏下方开始，且**只**偏移 36px：若旧的手工
          // topPad=36 又回来了，Scaffold 顶部会变成 72（双 36px）。
          expect(scaffoldRect.top, kWindowChromeHeight);
          expect(scaffoldRect.height, 1000 - kWindowChromeHeight);
        } else {
          // 非 Linux（Windows 本地测试宿主）：no-op，Scaffold 铺满无偏移。
          expect(find.byType(WindowChromeBar), findsNothing);
          expect(scaffoldRect.top, 0);
        }

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('uses the configured list layout for node elements', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = AppState();
      addTearDown(state.dispose);
      state.config.nodeEditorElementLayout = 'list';

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: PipelineEditorPage(
              video: VideoFile(id: 'list-layout', filename: 'Template'),
              onSave: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'node-editor-element-list-layout-',
              ),
        ),
        findsWidgets,
      );
      expect(find.byTooltip('元素独立窗口'), findsOneWidget);
      expect(find.byTooltip('属性独立窗口'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
    });
  });
}
