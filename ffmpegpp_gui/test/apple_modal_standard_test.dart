import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/cache_cleanup.dart';
import 'package:ffmpegpp_gui/widgets/animated_popup.dart';
import 'package:ffmpegpp_gui/widgets/app_alert_dialog.dart';
import 'package:ffmpegpp_gui/widgets/cache_cleanup_dialog.dart';
import 'package:ffmpegpp_gui/widgets/install_dialog.dart';
import 'package:ffmpegpp_gui/widgets/model_editor_sheet.dart';
import 'package:ffmpegpp_gui/widgets/theme_color_picker.dart';
import 'package:ffmpegpp_gui/widgets/toast.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassAccessibilityScope;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Future<void> _host(
  WidgetTester tester,
  Widget child, {
  bool mobile = false,
  Size size = const Size(800, 700),
  double scale = 1,
  bool accessibleNavigation = false,
  bool reduceTransparency = false,
  EdgeInsets padding = EdgeInsets.zero,
  EdgeInsets viewInsets = EdgeInsets.zero,
}) async {
  final previousPlatform = debugIsMobilePlatformOverride;
  debugIsMobilePlatformOverride = mobile;
  addTearDown(() => debugIsMobilePlatformOverride = previousPlatform);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = AppState();
  addTearDown(state.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: ThemeData(
          dialogTheme: const DialogThemeData(
            backgroundColor: Color(0xCCFFFFFF),
          ),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
            accessibleNavigation: accessibleNavigation,
            padding: padding,
            viewInsets: viewInsets,
          ),
          child: GlassAccessibilityScope(
            reduceMotion: true,
            reduceTransparency: reduceTransparency,
            child: child!,
          ),
        ),
        home: Scaffold(resizeToAvoidBottomInset: false, body: child),
      ),
    ),
  );
}

void main() {
  testWidgets('custom modal keeps its explicitly transparent host', (
    tester,
  ) async {
    await _host(
      tester,
      Builder(
        builder: (context) => Theme(
          data: Theme.of(context).copyWith(
            dialogTheme: const DialogThemeData(
              backgroundColor: Colors.transparent,
            ),
          ),
          child: const AppModalSurface(
            child: SizedBox(
              width: 240,
              height: 160,
              child: Text('Custom surface'),
            ),
          ),
        ),
      ),
    );
    final material = tester.widget<Material>(
      find
          .descendant(of: find.byType(Dialog), matching: find.byType(Material))
          .first,
    );
    expect(material.color, Colors.transparent);
    expect(tester.takeException(), isNull);
  });

  testWidgets('modal text surfaces remain opaque with translucent theme', (
    tester,
  ) async {
    await _host(
      tester,
      const AppAlertDialog(
        title: Text('Remove files?'),
        content: Text('The original files will be kept.'),
      ),
    );
    expect(
      tester.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor!.a,
      1,
    );
    expect(
      tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('explicit glass dialog respects manual reduce transparency', (
    tester,
  ) async {
    await _host(
      tester,
      const AppAlertDialog(
        backgroundColor: Color(0xAAFFFFFF),
        content: Text('Readable preview'),
      ),
      reduceTransparency: true,
    );
    expect(
      tester.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor!.a,
      1,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('menu focuses first command and supports arrows and Return', (
    tester,
  ) async {
    String? selected;
    await _host(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            selected = await showAnimatedMenu<String>(
              context: context,
              position: const Offset(40, 60),
              items: const [
                AnimatedMenuEntry(child: Text('Commands')),
                AnimatedMenuEntry(value: 'copy', child: Text('Copy')),
                AnimatedMenuEntry.divider(),
                AnimatedMenuEntry(value: 'paste', child: Text('Paste')),
              ],
            );
          },
          child: const Text('Open menu'),
        ),
      ),
    );
    await tester.tap(find.text('Open menu'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected, 'paste');
    expect(find.text('Paste'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('menu avoids safe areas and IME and dismisses with Escape', (
    tester,
  ) async {
    await _host(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showAnimatedMenu<String>(
            context: context,
            position: const Offset(0, 630),
            items: const [
              AnimatedMenuEntry(value: 'save', child: Text('Save changes')),
              AnimatedMenuEntry(value: 'close', child: Text('Close editor')),
            ],
          ),
          child: const Text('Open menu'),
        ),
      ),
      mobile: true,
      size: const Size(320, 640),
      padding: const EdgeInsets.fromLTRB(20, 48, 16, 24),
      viewInsets: const EdgeInsets.only(bottom: 230),
    );
    await tester.tap(find.text('Open menu'));
    await tester.pumpAndSettle();
    final row = find.ancestor(
      of: find.text('Save changes'),
      matching: find.byType(InkWell),
    );
    final bounds = tester.getRect(row);
    expect(bounds.left, greaterThanOrEqualTo(28));
    expect(bounds.top, greaterThanOrEqualTo(56));
    expect(bounds.bottom, lessThanOrEqualTo(402));
    expect(bounds.height, greaterThanOrEqualTo(44));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Save changes'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('toast wraps, announces, and stays until accessible dismissal', (
    tester,
  ) async {
    const message =
        'Could not save the export. Choose a writable folder and try again.';
    await _host(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showToast(context, message, type: ToastType.error),
          child: const Text('Show feedback'),
        ),
      ),
      mobile: true,
      size: const Size(320, 640),
      scale: 2,
      accessibleNavigation: true,
      reduceTransparency: true,
      padding: const EdgeInsets.only(top: 48),
    );
    await tester.tap(find.text('Show feedback'));
    await tester.pump();
    final text = find.byKey(const ValueKey('app-toast-message'));
    final paragraph = tester.renderObject<RenderParagraph>(text);
    expect(
      paragraph.size.height,
      greaterThanOrEqualTo(
        paragraph.getMaxIntrinsicHeight(paragraph.size.width) - 0.01,
      ),
    );
    final announcements = find.ancestor(
      of: text,
      matching: find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.liveRegion == true,
      ),
    );
    expect(announcements, findsOneWidget);
    final surface = tester.widget<Container>(
      find.byKey(const ValueKey('app-toast-surface')),
    );
    expect((surface.decoration! as BoxDecoration).color!.a, 1);
    expect(find.byType(BackdropFilter), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    expect(text, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-toast-dismiss')));
    await tester.pump();
    expect(text, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'model sheet reflows actions at large text and keeps local draft',
    (tester) async {
      final entry = AiModelEntry(id: 'original');
      await _host(
        tester,
        ModelEditorSheet(
          entry: entry,
          isNew: false,
          defaultContextWindow: 8192,
          defaultMaxTokens: 1024,
          defaultTemperature: 1,
          isZh: false,
          cardStyle: 'theme',
          pillStyle: 'theme',
        ),
        mobile: true,
        size: const Size(320, 700),
        scale: 2,
      );
      final done = find.byKey(const ValueKey('model_sheet_done'));
      final cancel = find.byKey(const ValueKey('model_sheet_cancel'));
      expect(tester.getRect(done).bottom, lessThan(tester.getRect(cancel).top));
      expect(tester.getSize(done).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(cancel).height, greaterThanOrEqualTo(48));
      final id = find.descendant(
        of: find.byKey(const ValueKey('model_sheet_id')),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(id);
      await tester.enterText(id, 'draft');
      expect(entry.id, 'original');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('install choices survive narrow width and large text', (
    tester,
  ) async {
    await _host(
      tester,
      const FfmpegInstallDialog(),
      size: const Size(320, 640),
      scale: 2,
    );
    expect(find.text('安装 FFmpeg'), findsOneWidget);
    await tester.ensureVisible(find.text('取消'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('cleanup announces result without opening another modal', (
    tester,
  ) async {
    await _host(
      tester,
      CacheCleanupDialog(
        isZh: false,
        onCleanup: (_) async =>
            const CacheCleanupResult(deletedFiles: 2, freedBytes: 2048),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('cache-cleanup-caches')));
    await tester.pumpAndSettle();
    final result = find.byKey(const ValueKey('cache-cleanup-result'));
    expect(result, findsOneWidget);
    expect(
      find.ancestor(
        of: result,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.liveRegion == true,
        ),
      ),
      findsOneWidget,
    );
    expect(find.byType(AppAlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('color presets expose names and keep a clear cancel action', (
    tester,
  ) async {
    await _host(
      tester,
      const ThemeColorPicker(initial: Color(0xFF5E6AD2), isZh: false),
    );
    expect(find.byTooltip('Cancel'), findsOneWidget);
    final preset = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          widget.properties.button == true &&
          widget.properties.label == '#5E6AD2' &&
          widget.properties.selected == true,
    );
    expect(preset, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
