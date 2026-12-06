import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_design_tokens.dart';
import 'package:ffmpegpp_gui/widgets/ai_workflow_card.dart';
import 'package:ffmpegpp_gui/widgets/glass_panel.dart';
import 'package:ffmpegpp_gui/widgets/node_editor_chrome.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Widget _host(Widget child, {double scale = 1, AppState? state}) {
  final app = MaterialApp(
    theme: ThemeData.light(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
      child: child!,
    ),
    home: Scaffold(
      body: Center(child: SizedBox(width: 320, child: child)),
    ),
  );
  return state == null
      ? app
      : ChangeNotifierProvider<AppState>.value(value: state, child: app);
}

void main() {
  testWidgets('node search grows at 2x and exposes a 44-point clear action', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'crop');
    addTearDown(controller.dispose);
    var cleared = false;
    await tester.pumpWidget(
      _host(
        NodeEditorSearchField(
          fieldKey: const ValueKey('editor-search'),
          controller: controller,
          label: 'Search nodes',
          hintText: 'Filter this category',
          clearLabel: 'Clear search',
          onChanged: (_) {},
          onClear: () {
            cleared = true;
            controller.clear();
          },
        ),
        scale: 2,
      ),
    );
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration?.labelText, 'Search nodes');
    expect(field.textInputAction, TextInputAction.search);
    expect(
      field.decoration?.fillColor,
      AppDesignTokens.input(Brightness.light),
    );
    expect(tester.getSize(find.byType(TextField)).height, greaterThan(44));
    final clear = find.byTooltip('Clear search');
    final clearSize = tester.getSize(clear);
    expect(clearSize.width, greaterThanOrEqualTo(44));
    expect(clearSize.height, greaterThanOrEqualTo(44));
    await tester.tap(clear);
    await tester.pump();
    expect(cleared, isTrue);
    expect(controller.text, isEmpty);
    expect(find.byTooltip('Clear search'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dense search stays readable and exposes an opaque input', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        NodeEditorSearchField(
          controller: controller,
          label: 'Search nodes',
          hintText: 'Filter this category',
          clearLabel: 'Clear search',
          dense: true,
          onChanged: (_) {},
          onClear: controller.clear,
        ),
        scale: 2,
      ),
    );
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.style?.fontSize, 13);
    expect(field.decoration?.fillColor?.a, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'editor toggle has both off-state semantics and keyboard action',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _host(
          // Match the rail's loose horizontal constraints. A directly nested
          // child must otherwise obey the host's tight 320-point width, even
          // when its button style requests a 44-point maximum.
          Align(
            child: NodeEditorToolButton(
              icon: Icons.search,
              label: 'Probe',
              selected: false,
              onPressed: () => taps++,
            ),
          ),
        ),
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.toggled == false,
        ),
        findsOneWidget,
      );
      final size = tester.getSize(find.byType(IconButton));
      expect(size.width, 44);
      expect(size.height, 44);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('content frame stays solid while only the rail is floating', (
    tester,
  ) async {
    final state = AppState();
    state.config.glassEffect = 'gray';
    state.config.menuStyle = 'gray';
    addTearDown(state.dispose);
    await tester.pumpWidget(
      _host(
        const SizedBox(
          height: 180,
          child: Row(
            children: [
              Expanded(
                child: NodeEditorPanelFrame(
                  header: Text('Properties'),
                  child: Text('Parameters'),
                ),
              ),
              NodeEditorToolRail(children: [Icon(Icons.zoom_in)]),
            ],
          ),
        ),
        state: state,
      ),
    );
    final frame = tester.widget<GlassPanel>(
      find.descendant(
        of: find.byType(NodeEditorPanelFrame),
        matching: find.byType(GlassPanel),
      ),
    );
    final rail = tester.widget<GlassPanel>(
      find.descendant(
        of: find.byType(NodeEditorToolRail),
        matching: find.byType(GlassPanel),
      ),
    );
    expect(frame.surfaceStyle, GlassSurfaceStyle.solid);
    expect(rail.surfaceStyle, GlassSurfaceStyle.glass);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'workflow keeps final answer visible with 2x text and disclosure',
    (tester) async {
      final state = AppState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        _host(
          const SingleChildScrollView(
            child: AiWorkflowCard(
              active: false,
              summary: 'Generation details for this media conversion',
              process: Text('Inspect and prepare the graph'),
              answer: Text('Final answer'),
              style: 'gray',
            ),
          ),
          scale: 2,
          state: state,
        ),
      );
      expect(find.text('Final answer'), findsOneWidget);
      expect(find.text('Inspect and prepare the graph'), findsNothing);
      await tester.tap(
        find.text('Generation details for this media conversion'),
      );
      await tester.pump();
      expect(find.text('Inspect and prepare the graph'), findsOneWidget);
      expect(find.text('Final answer'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
