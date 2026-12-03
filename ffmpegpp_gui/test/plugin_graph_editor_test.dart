import 'dart:async';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/pages/quick_config_page.dart';
import 'package:ffmpegpp_gui/plugins/plugin_node_catalog.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/plugin_step_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'plugin_graph_policy_test.dart' as policy;
import 'plugin_node_test.dart' as fixture;

AppState stateForTest() {
  final state = AppState();
  state.config
    ..pluginsEnabled = true
    ..aiEnabled = false
    ..language = 'en'
    ..cardStyle = 'gray'
    ..menuStyle = 'gray'
    ..pillStyle = 'gray';
  return state;
}

Widget host(AppState state, Widget child) =>
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(body: child),
      ),
    );

void main() {
  setUp(() => PluginNodeCatalog.instance.clear());
  tearDown(() => PluginNodeCatalog.instance.clear());

  testWidgets('changed file context rejects stale optional editor response', (
    tester,
  ) async {
    final state = stateForTest();
    final manifest = fixture.fixture();
    final node = fixture.pluginNode(manifest);
    final first = Completer<Map<String, dynamic>>();
    final second = Completer<Map<String, dynamic>>();
    var calls = 0;
    Widget editor(String name) => host(
      state,
      PluginStepEditor(
        node: node,
        isZh: false,
        onChanged: () {},
        hostEditable: true,
        fileContext: {
          'schema_version': 1,
          'phase': 'design',
          'source': {'name': name},
          'input': null,
        },
        loadEditor: () => ++calls == 1 ? first.future : second.future,
      ),
    );
    Map<String, dynamic> response(String label) => {
      'fields': [
        {...manifest.nodes.single.fields.single.toJson(), 'label': label},
      ],
    };
    await tester.pumpWidget(editor('one.wav'));
    expect(calls, 1);
    await tester.pumpWidget(editor('two.wav'));
    expect(calls, 2);
    second.complete(response('Current context'));
    await tester.pump();
    expect(find.text('Current context'), findsOneWidget);
    first.complete(response('Stale context'));
    await tester.pump();
    expect(find.text('Current context'), findsOneWidget);
    expect(find.text('Stale context'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  testWidgets('shared footer clears user color back to snapshot default', (
    tester,
  ) async {
    final state = stateForTest();
    final node = fixture.pluginNode(
      policy.manifestWith({'default_color': '#123456'}),
    );
    await tester.pumpWidget(
      host(
        state,
        StatefulBuilder(
          builder: (context, setState) => NodeCustomizationFooter(
            node: node,
            isZh: false,
            onChanged: () => setState(() {}),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(ValueKey('p_node_color_${0xFFEF4444}')));
    expect(node.params['node_color'], 0xFFEF4444);
    await tester.tap(find.byKey(const ValueKey('p_node_color_default')));
    expect(node.params.containsKey('node_color'), isFalse);
    expect(node.displayNodeColor, 0xFF123456);
    await tester.enterText(
      find.byKey(const ValueKey('p_node_name')),
      'My processor',
    );
    expect(node.params['node_name'], 'My processor');
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  testWidgets(
    'MCP creates qualified plugin identities and shares deny validation',
    (tester) async {
      const channel = MethodChannel('window_manager');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'isMaximized' ? false : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = stateForTest();
      final manifest = policy.manifestWith({
        'connection_rules': {
          'upstream': {
            'deny': [
              {'category': 'source'},
            ],
          },
        },
      });
      PluginNodeCatalog.instance.replaceAll([manifest]);
      await tester.pumpWidget(
        host(
          state,
          PipelineEditorPage(
            video: VideoFile(id: 'template', filename: 'Template.wav'),
            onSave: (_) {},
            initialGraph: PipelineGraph(
              nodes: [
                PipelineNode(id: 'source', type: PipelineStepType.start),
                PipelineNode(id: 'output', type: PipelineStepType.output),
              ],
              connections: [
                PipelineConnection(
                  id: 'initial',
                  fromNodeId: 'source',
                  toNodeId: 'output',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        () => state.mcpOnAddNode!('plugin', 400, 400),
        throwsArgumentError,
      );
      final id = state.mcpOnAddNode!(
        'plugin:org.ffmpegpp.volume/volume',
        400,
        400,
      );
      expect(id, isNotEmpty);
      final sourceId = state.mcpOnListNodes!().singleWhere((node) => node['type'] == 'start')['id'] as String;
      expect(state.mcpOnConnect!(sourceId, id), isFalse);
      final delegate =
          tester.state(find.byType(PipelineEditorPage)) as PanelHostDelegate;
      final before = delegate.panelSnapshot(DetachedPanel.ai)['graph'] as Map;
      expect((before['connections'] as List), hasLength(1));
      final props =
          delegate.panelSnapshot(DetachedPanel.properties)['props'] as Map;
      expect(props['fileContext'], {
        'schema_version': 1,
        'phase': 'design',
        'source': null,
        'input': null,
      });
      PluginNodeCatalog.instance.replaceAll([fixture.fixture()]);
      expect(state.mcpOnConnect!(sourceId, id), isTrue);
      await tester.pump();
      final editor = tester.widget<PluginStepEditor>(
        find.byType(PluginStepEditor).first,
      );
      expect(editor.fileContext, props['fileContext']);
      expect(find.byType(NodeCustomizationFooter), findsWidgets);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    },
  );

  for (final transformed in [false, true]) {
    testWidgets(
      'quick plugin editor receives source and ${transformed ? "unknown transformed" : "direct"} input',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final state = stateForTest();
        final manifest = fixture.fixture();
        PluginNodeCatalog.instance.replaceAll([manifest]);
        final node = fixture.pluginNode(manifest);
        final config = QuickConfig(
          id: 'q',
          fileType: QuickFileType.audio,
          nodes: [
            if (transformed)
              PipelineNode(id: 'first', type: PipelineStepType.audioVolume),
            node,
          ],
        );
        await tester.pumpWidget(
          host(
            state,
            QuickConfigPage(
              config: config,
              isZh: false,
              onSave: (_) async {},
              video: VideoFile(
                id: 'source',
                filepath: '/private/source.wav',
                filename: 'source.wav',
                fileMediaType: MediaType.audio,
                parsed: true,
                duration: 2,
                sizeMb: 1,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final row = find.byKey(const ValueKey('quick_node_p'));
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pumpAndSettle();
        final context = tester
            .widget<PluginStepEditor>(find.byType(PluginStepEditor))
            .fileContext!;
        expect((context['source'] as Map)['name'], 'source.wav');
        expect(context['source'].toString(), isNot(contains('/private/')));
        expect(context['input'], transformed ? isNull : isA<Map>());
        if (!transformed) {
          expect((context['input'] as Map)['provenance'], 'current');
        }
        expect(find.byType(NodeCustomizationFooter), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        state.dispose();
      },
    );
  }
}
