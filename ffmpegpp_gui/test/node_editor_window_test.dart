import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/glass_panel.dart';
import 'package:ffmpegpp_gui/widgets/node_editor_chrome.dart';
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

Future<void> _mount(
  WidgetTester tester,
  Size size, {
  bool mobile = false,
  EdgeInsets safeArea = EdgeInsets.zero,
  double zoomScale = 1,
  double textScale = 1,
}) async {
  debugIsMobilePlatformOverride = mobile;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = AppState();
  addTearDown(state.dispose);
  state.config
    ..language = 'en'
    ..aiEnabled = false
    ..glassEffect = 'blur'
    ..editorZoomScale = zoomScale
    ..useNodeEditorLandscape = size.width > size.height && mobile;
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            padding: safeArea,
            viewPadding: safeArea,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: PipelineEditorPage(
          video: VideoFile(id: 'window-regression', filename: 'Template'),
          onSave: (_) {},
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  bool? previousMobile;
  const windowChannel = MethodChannel('window_manager');
  setUp(() {
    previousMobile = debugIsMobilePlatformOverride;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (_) async => false);
  });
  tearDown(() {
    debugIsMobilePlatformOverride = previousMobile;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
  });

  test(
    'collapsed sections release their space while keeping headers reachable',
    () {
      final layout = EditorPanelLayout.fromState(
        hidden: false,
        floating: false,
        combinedExternal: false,
        elementsExternal: false,
        propertiesExternal: false,
      );
      final heights = layout.sectionHeights(
        maxHeight: 600,
        elementsFraction: 0.4,
        dividerHeight: 12,
        elementsExpanded: false,
        headerHeight: 44,
      );
      expect(heights.elements, 44);
      expect(heights.properties, 556);
      expect(heights.divider, 0);
      final short = layout.sectionHeights(
        maxHeight: 40,
        elementsFraction: 0.99,
        dividerHeight: 12,
      );
      expect(short.elements + short.properties + short.divider, 40);
      expect(short.elements, greaterThanOrEqualTo(0));
      expect(short.properties, greaterThanOrEqualTo(0));
    },
  );

  for (final size in [const Size(1440, 900), const Size(650, 420)]) {
    testWidgets(
      'desktop title actions stay compact at ${size.width} with large text',
      (tester) async {
        await _mount(tester, size, textScale: 2);
        for (final panel in ['elements', 'properties']) {
          final section = find.byKey(ValueKey('editor-$panel-section'));
          final frame = tester.widget<NodeEditorPanelFrame>(
            find.descendant(
              of: section,
              matching: find.byType(NodeEditorPanelFrame),
            ),
          );
          expect(tester.getSize(find.byWidget(frame.header)).height, 32);
          for (final tooltip in [
            'Minimize',
            'Float out',
            'Open $panel window',
            'Hide',
          ]) {
            final action = find.descendant(
              of: section,
              matching: _tooltip(tooltip),
            );
            expect(tester.getSize(action), const Size.square(28));
            expect(action.hitTestable(), findsOneWidget);
          }
          final title = find.descendant(
            of: section,
            matching: find.text(
              panel == 'elements' ? 'Elements' : 'Properties',
            ),
          );
          expect(tester.widget<Text>(title).overflow, TextOverflow.ellipsis);
          if (size.width == 1440) {
            expect(tester.getSize(section).width, closeTo(620, 0.01));
          }
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }

  testWidgets('desktop sidebar defaults to 380 and remains resizable', (
    tester,
  ) async {
    await _mount(tester, const Size(1440, 900));
    final elements = find.byKey(const ValueKey('editor-elements-section'));
    final properties = find.byKey(const ValueKey('editor-properties-section'));
    final handle = find.byKey(const ValueKey('editor-sidebar-resize'));
    expect(tester.getSize(elements).width, closeTo(380, 0.01));
    expect(tester.getSize(properties).width, closeTo(380, 0.01));

    final resize = await tester.startGesture(tester.getCenter(handle));
    await resize.moveBy(const Offset(-20, 0));
    await tester.pump();
    final before = tester.getSize(elements).width;
    await resize.moveBy(const Offset(-80, 0));
    await tester.pump();
    expect(tester.getSize(elements).width, closeTo(before + 80, 0.01));
    expect(tester.getSize(properties).width, tester.getSize(elements).width);
    await resize.moveBy(const Offset(-1000, 0));
    await tester.pump();
    expect(tester.getSize(elements).width, closeTo(620, 0.01));
    await resize.moveBy(const Offset(1000, 0));
    await tester.pump();
    expect(tester.getSize(elements).width, closeTo(320, 0.01));
    await resize.up();
    await tester.pump();

    await tester.tap(handle);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(handle);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getSize(elements).width, closeTo(380, 0.01));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'independent panes collapse, float, resize and restore live contents',
    (tester) async {
      await _mount(tester, const Size(1400, 900));
      final elements = find.byKey(const ValueKey('editor-elements-section'));
      final properties = find.byKey(
        const ValueKey('editor-properties-section'),
      );
      final frame = find.descendant(
        of: elements,
        matching: find.byType(NodeEditorPanelFrame),
      );
      final propertyFrame = find.descendant(
        of: properties,
        matching: find.byType(NodeEditorPanelFrame),
      );
      final frameElement = frame.evaluate().single;
      final propertyElement = propertyFrame.evaluate().single;
      final query = find.byKey(const ValueKey('node-picker-query'));
      final queryElement = query.evaluate().single;
      expect(find.text('Elements / Properties'), findsNothing);
      expect(find.byType(NodeEditorPanelFrame), findsNWidgets(2));
      await tester.enterText(query, 'crop');
      await tester.pump();
      final beforeProperties = tester.getSize(properties).height;
      await tester.tap(
        find.descendant(of: elements, matching: _tooltip('Minimize')),
      );
      await tester.pump();
      expect(tester.getSize(properties).height, greaterThan(beforeProperties));
      expect(tester.getSize(elements).height, 32);
      expect(queryElement.mounted, isTrue);
      await tester.tap(
        find.descendant(of: elements, matching: _tooltip('Expand')),
      );
      await tester.pump();
      await tester.tap(
        find.descendant(of: elements, matching: _tooltip('Float out')),
      );
      await tester.pump();
      expect(frame.evaluate().single, same(frameElement));
      expect(propertyFrame.evaluate().single, same(propertyElement));
      final beforeDrag = tester.getRect(frame);
      final propertiesBeforeDrag = tester.getRect(propertyFrame);
      final drag = await tester.startGesture(
        tester.getTopLeft(frame) + const Offset(50, 24),
      );
      await drag.moveBy(const Offset(-30, 0));
      await tester.pump();
      final dragOrigin = tester.getTopLeft(frame);
      expect((dragOrigin.dx - beforeDrag.left).abs(), lessThanOrEqualTo(30));
      await drag.moveBy(const Offset(-40, 40));
      await tester.pump();
      expect(tester.getTopLeft(frame), dragOrigin + const Offset(-40, 40));
      await drag.up();
      await tester.pump();
      expect(tester.getRect(propertyFrame), propertiesBeforeDrag);
      final beforeWidth = tester.getSize(frame).width;
      await tester.drag(
        find.byKey(const ValueKey('editor-elements-resize')),
        const Offset(80, 0),
      );
      await tester.pump();
      expect(tester.getSize(frame).width, greaterThan(beforeWidth));
      await tester.tap(
        find.descendant(of: elements, matching: _tooltip('Minimize')),
      );
      await tester.pump();
      expect(tester.getSize(frame).height, 32);
      await tester.tap(
        find.descendant(of: elements, matching: _tooltip('Expand')),
      );
      await tester.pump();
      expect(queryElement.mounted, isTrue);
      await tester.tap(
        find.descendant(of: elements, matching: _tooltip('Hide')),
      );
      await tester.pump();
      expect(frameElement.mounted, isTrue);
      expect(propertyFrame.evaluate().single, same(propertyElement));
      expect(
        find.descendant(of: properties, matching: _tooltip('Float out')),
        findsOneWidget,
      );
      await tester.tap(_tooltip('Show elements').last);
      await tester.pump();
      expect(frame.evaluate().single, same(frameElement));
      expect(tester.widget<TextField>(query).controller!.text, 'crop');
      await tester.tap(
        find.descendant(of: elements, matching: _tooltip('Dock back')),
      );
      await tester.pump();
      expect(frame.evaluate().single, same(frameElement));
      await tester.tap(
        find.descendant(of: properties, matching: _tooltip('Float out')),
      );
      await tester.pump();
      final floatingProperties = tester.getRect(propertyFrame);
      await tester.tap(
        find.descendant(of: elements, matching: _tooltip('Hide')),
      );
      await tester.pump();
      expect(tester.getRect(propertyFrame), floatingProperties);
      await tester.tap(_tooltip('Show elements').last);
      await tester.pump();
      expect(tester.getRect(propertyFrame), floatingProperties);
      expect(propertyFrame.evaluate().single, same(propertyElement));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  for (final panel in ['elements', 'properties']) {
    testWidgets(
      '$panel floating position stays fixed when the docked sibling resizes',
      (tester) async {
        await _mount(tester, const Size(1400, 900));
        final floating = find.byKey(ValueKey('editor-$panel-section'));
        final sibling = find.byKey(
          ValueKey(
            'editor-${panel == 'elements' ? 'properties' : 'elements'}-section',
          ),
        );
        await tester.tap(
          find.descendant(of: floating, matching: _tooltip('Float out')),
        );
        await tester.pump();
        final before = tester.getRect(floating);
        final siblingWidth = tester.getSize(sibling).width;
        // Use the divider portion above or below the floating pane.
        final sidebarHandle = find.byKey(
          const ValueKey('editor-sidebar-resize'),
        );
        final handleBounds = tester.getRect(sidebarHandle);
        final dragStart = Offset(
          handleBounds.center.dx,
          before.top > handleBounds.top + 24
              ? handleBounds.top + 12
              : handleBounds.bottom - 12,
        );
        expect(before.contains(dragStart), isFalse);
        await tester.dragFrom(dragStart, const Offset(60, 0));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.getSize(sibling).width, lessThan(siblingWidth));
        expect(tester.getRect(floating), before);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      '$panel floating right edge follows resizing without moving its left edge',
      (tester) async {
        await _mount(tester, const Size(1400, 900));
        final floating = find.byKey(ValueKey('editor-$panel-section'));
        await tester.tap(
          find.descendant(of: floating, matching: _tooltip('Float out')),
        );
        await tester.pump();
        // Leave room for growth without hitting the viewport's right clamp.
        await tester.dragFrom(
          tester.getTopLeft(floating) + const Offset(50, 24),
          const Offset(-200, 0),
        );
        await tester.pump();
        final resize = await tester.startGesture(
          tester.getCenter(find.byKey(ValueKey('editor-$panel-resize'))),
        );
        await resize.moveBy(const Offset(20, 0));
        await tester.pump();
        final before = tester.getRect(floating);
        await resize.moveBy(const Offset(40, 0));
        await tester.pump();
        final after = tester.getRect(floating);
        expect(after.left, closeTo(before.left, 0.01));
        expect(after.right, closeTo(before.right + 40, 0.01));
        await resize.up();
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }

  testWidgets(
    'short narrow desktop panes keep forms and rail actions accessible',
    (tester) async {
      await _mount(tester, const Size(650, 420));
      final elements = find.byKey(const ValueKey('editor-elements-section'));
      final properties = find.byKey(
        const ValueKey('editor-properties-section'),
      );
      final toolbar = find.byKey(const ValueKey('editor-desktop-toolbar'));
      final rail = find.byType(NodeEditorToolRail);
      for (final panel in [elements, properties]) {
        expect(tester.getSize(panel).width, greaterThanOrEqualTo(320));
        expect(
          tester.getRect(toolbar).bottom,
          lessThanOrEqualTo(tester.getRect(panel).top),
        );
        expect(
          tester.getRect(rail).right,
          lessThanOrEqualTo(tester.getRect(panel).left),
        );
      }
      expect(
        tester.getRect(elements).bottom,
        lessThanOrEqualTo(tester.getRect(properties).top),
      );
      final beforeWidth = tester.getSize(elements).width;
      await tester.drag(
        find.byKey(const ValueKey('editor-elements-resize')),
        const Offset(-24, 0),
      );
      await tester.pump();
      expect(tester.getSize(elements).width, greaterThan(beforeWidth));
      expect(tester.getSize(properties).width, tester.getSize(elements).width);
      await tester.tap(
        find.descendant(of: elements, matching: _tooltip('Hide')),
      );
      await tester.pump();
      await tester.tap(_tooltip('Show elements').last);
      await tester.pump();
      final hideLogic = _tooltip('Hide logic');
      await tester.ensureVisible(hideLogic);
      await tester.tap(hideLogic);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  for (final scenario in [
    (
      name: 'portrait',
      size: const Size(390, 844),
      safeArea: const EdgeInsets.fromLTRB(24, 44, 20, 34),
    ),
    (
      name: 'narrow portrait',
      size: const Size(320, 700),
      safeArea: const EdgeInsets.fromLTRB(30, 30, 30, 24),
    ),
    (
      name: 'landscape',
      size: const Size(844, 390),
      safeArea: const EdgeInsets.fromLTRB(60, 12, 30, 24),
    ),
  ]) {
    testWidgets(
      'mobile ${scenario.name} keeps chrome inside safe area with a full canvas',
      (tester) async {
        await _mount(
          tester,
          scenario.size,
          mobile: true,
          safeArea: scenario.safeArea,
          zoomScale: 1.6,
        );
        final bodyBounds = tester.getRect(
          find.descendant(
            of: find.byType(PipelineEditorPage),
            matching: find.byType(Scaffold),
          ),
        );
        final safeBounds = Rect.fromLTRB(
          bodyBounds.left + scenario.safeArea.left,
          bodyBounds.top + scenario.safeArea.top,
          bodyBounds.right - scenario.safeArea.right,
          bodyBounds.bottom - scenario.safeArea.bottom,
        );
        final toolbar = find.byKey(const ValueKey('editor-mobile-toolbar'));
        expect(
          tester.getRect(toolbar).left,
          greaterThanOrEqualTo(safeBounds.left + 8),
        );
        expect(
          tester.getRect(toolbar).right,
          lessThanOrEqualTo(safeBounds.right - 8),
        );
        expect(tester.getRect(toolbar).top, closeTo(safeBounds.top + 8, 0.01));
        expect(
          tester
              .getSize(
                find.ancestor(
                  of: find.byType(InteractiveViewer),
                  matching: find.byType(GlassPanel),
                ),
              )
              .width,
          bodyBounds.width,
        );
        final zoom = find.byKey(const ValueKey('editor-mobile-zoom-controls'));
        expect(tester.getRect(zoom).left, closeTo(safeBounds.left + 8, 0.01));
        expect(
          tester.getRect(zoom).bottom,
          closeTo(safeBounds.bottom - 6, 0.01),
        );

        final info = find.byKey(const ValueKey('editor-mobile-file-info'));
        expect(
          tester.getRect(info).left,
          greaterThanOrEqualTo(tester.getRect(zoom).right + 8),
        );
        expect(tester.getRect(info).right, lessThanOrEqualTo(safeBounds.right));
        final more = _tooltip('More actions');
        await tester.ensureVisible(more);
        await tester.pump();
        expect(more.hitTestable(), findsOneWidget);

        final node = find.byWidgetPredicate((widget) {
          final key = widget.key;
          return key is ValueKey<String> && key.value.startsWith('node-');
        }).first;
        await tester.tap(node);
        await tester.pump();
        final frame = find.byType(NodeEditorPanelFrame);
        void expectSafePanel() {
          final bounds = tester.getRect(frame);
          expect(bounds.left, greaterThanOrEqualTo(safeBounds.left));
          expect(bounds.right, lessThanOrEqualTo(safeBounds.right));
          expect(
            bounds.top,
            greaterThanOrEqualTo(tester.getRect(toolbar).bottom + 8),
          );
          expect(bounds.bottom, lessThanOrEqualTo(safeBounds.bottom));
        }

        expectSafePanel();
        await tester.tap(_tooltip('Float out'));
        await tester.pump();
        await tester.dragFrom(
          tester.getTopLeft(frame) + const Offset(70, 24),
          const Offset(-1000, -1000),
        );
        await tester.pump();
        expectSafePanel();
        await tester.dragFrom(
          tester.getTopLeft(frame) + const Offset(70, 24),
          const Offset(1000, 1000),
        );
        await tester.pump();
        expectSafePanel();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }

  testWidgets(
    'mobile properties keep touch targets and restore with large text',
    (tester) async {
      await _mount(tester, const Size(390, 844), mobile: true, textScale: 2);
      final node = find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> && key.value.startsWith('node-');
      }).first;
      await tester.tap(node);
      await tester.pump();
      final frame = find.byType(NodeEditorPanelFrame);
      final element = frame.evaluate().single;
      final width = tester.getSize(frame).width;
      for (final tooltip in [
        'Minimize',
        'Float out',
        'Collapse (restore from the top bar)',
      ]) {
        final action = find.descendant(of: frame, matching: _tooltip(tooltip));
        expect(tester.getSize(action), const Size.square(44));
        expect(action.hitTestable(), findsOneWidget);
      }
      await tester.drag(
        find.byKey(const ValueKey('editor-mobile-panel-resize')),
        const Offset(40, 0),
      );
      await tester.pump();
      expect(tester.getSize(frame).width, lessThan(width));
      await tester.tap(_tooltip('Float out'));
      await tester.pump();
      expect(frame.evaluate().single, same(element));
      await tester.tap(_tooltip('Minimize'));
      await tester.pump();
      expect(tester.getSize(frame).height, 48);
      await tester.tap(_tooltip('Expand'));
      await tester.pump();
      await tester.tap(_tooltip('Collapse (restore from the top bar)'));
      await tester.pump();
      expect(element.mounted, isTrue);
      await tester.tap(_tooltip('Show properties'));
      await tester.pump();
      expect(frame.evaluate().single, same(element));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
