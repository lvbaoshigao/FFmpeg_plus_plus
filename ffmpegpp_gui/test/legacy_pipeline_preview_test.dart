import 'dart:convert';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/legacy_pipeline_preview_page.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _PreviewConfig extends ConfigService {
  final settings = AppConfig()
    ..language = 'en'
    ..aiEnabled = true
    ..autosaveEnabled = true
    ..cardStyle = 'gray';
  @override
  AppConfig get config => settings;
  @override
  void dispose() {}
}

class _PreviewState extends AppState {
  final settings = _PreviewConfig();
  @override
  ConfigService get configService => settings;
}

PipelineGraph _fixture() => PipelineGraph(
  nodes: [
    PipelineNode(
      id: 'raw',
      type: PipelineStepType.unknown,
      unknownTypeId: 219,
      params: {
        'vendor': {
          'nested': [1, true, null, 'opaque value'],
        },
      },
    ),
    PipelineNode(
      id: 'gate',
      type: PipelineStepType.start,
      gateType: 'and',
      params: {'threshold': 3},
    ),
  ],
  connections: [
    PipelineConnection(
      id: 'control-wire',
      fromNodeId: 'raw',
      toNodeId: 'gate',
      kind: 'control',
    ),
  ],
  logicBlocks: [
    LogicBlock(
      id: 'loop',
      type: LogicBlockType.loop,
      name: 'Repeat selection',
      childNodeIds: ['raw', 'gate'],
      params: {
        'count': 3,
        'extra': [false, 'kept'],
      },
    ),
  ],
);

Future<void> _mount(
  WidgetTester tester, {
  required PipelineGraph graph,
  required ValueChanged<LegacyPipelineConversionResult?> onResult,
  double width = 1000,
  double height = 950,
  double textScale = 1,
  bool dark = true,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = _PreviewState();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: dark
            ? AppTheme.dark(glassEffect: 'none')
            : AppTheme.light(glassEffect: 'none'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => onResult(
                await Navigator.push<LegacyPipelineConversionResult>(
                  context,
                  MaterialPageRoute<LegacyPipelineConversionResult>(
                    builder: (_) => LegacyPipelinePreviewPage(
                      graph: graph,
                      name: 'Legacy example',
                      description: 'Original description',
                    ),
                  ),
                ),
              ),
              child: const Text('Open preview'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open preview'));
  await tester.pumpAndSettle();
}

Future<void> _confirmConversion(
  WidgetTester tester, {
  bool keepOriginal = true,
}) async {
  await tester.tap(find.byKey(const ValueKey('legacy-preview-convert')));
  await tester.pumpAndSettle();
  final checkbox = tester.widget<CheckboxListTile>(
    find.byKey(const ValueKey('legacy-convert-keep-original')),
  );
  expect(checkbox.value, isTrue);
  if (!keepOriginal) {
    await tester.ensureVisible(
      find.byKey(const ValueKey('legacy-convert-keep-original')),
    );
    await tester.tap(
      find.byKey(const ValueKey('legacy-convert-keep-original')),
    );
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(
    find.byKey(const ValueKey('legacy-convert-confirm')),
  );
  await tester.tap(find.byKey(const ValueKey('legacy-convert-confirm')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'short landscape at 2x text keeps browsing and conversion usable',
    (tester) async {
      LegacyPipelineConversionResult? result;
      await _mount(
        tester,
        graph: _fixture(),
        onResult: (value) => result = value,
        width: 650,
        height: 390,
        textScale: 2,
      );
      await tester.tap(find.text('Connections (1)'));
      await tester.pumpAndSettle();
      expect(find.text('1. Logic control flow'), findsOneWidget);
      await _confirmConversion(tester);
      expect(result?.convert, isTrue);
      expect(result?.keepOriginal, isTrue);
    },
  );

  testWidgets(
    'preview exposes raw nodes, control connections and logic without editing',
    (tester) async {
      final graph = _fixture();
      final before = jsonEncode(graph.toJson());
      LegacyPipelineConversionResult? result;
      await _mount(tester, graph: graph, onResult: (value) => result = value);
      expect(find.text('Legacy config · Read-only preview'), findsOneWidget);
      expect(find.text('Original description'), findsOneWidget);
      expect(find.text('Original type ID: 219'), findsOneWidget);
      expect(find.textContaining('opaque value'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(Slider), findsNothing);
      expect(find.byType(Switch), findsNothing);
      final state = Provider.of<AppState>(
        tester.element(find.byType(LegacyPipelinePreviewPage)),
        listen: false,
      );
      expect(state.mcpOnSave, isNull);
      expect(state.mcpOnModifyNode, isNull);
      await tester.tap(find.text('Connections (1)'));
      await tester.pumpAndSettle();
      expect(find.text('1. Logic control flow'), findsOneWidget);
      expect(find.text('ID: control-wire'), findsOneWidget);
      expect(find.textContaining('From: Unknown (raw)'), findsOneWidget);
      expect(find.textContaining('To: AND (gate)'), findsOneWidget);
      await tester.tap(find.text('Logic blocks (1)'));
      await tester.pumpAndSettle();
      expect(find.text('1. Loop · Repeat selection'), findsOneWidget);
      expect(find.textContaining('"count": 3'), findsOneWidget);
      expect(
        find.textContaining('Child nodes: Unknown (raw), AND (gate)'),
        findsOneWidget,
      );
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(result?.convert, isFalse);
      expect(jsonEncode(graph.toJson()), before);
    },
  );

  testWidgets('only explicit convert returns true and graph stays intact', (
    tester,
  ) async {
    final graph = _fixture();
    final before = jsonEncode(graph.toJson());
    LegacyPipelineConversionResult? result;
    await _mount(tester, graph: graph, onResult: (value) => result = value);
    await _confirmConversion(tester);
    expect(result?.convert, isTrue);
    expect(result?.keepOriginal, isTrue);
    expect(jsonEncode(graph.toJson()), before);
  });

  testWidgets('unchecked retention is returned with confirmed conversion', (
    tester,
  ) async {
    LegacyPipelineConversionResult? result;
    await _mount(
      tester,
      graph: _fixture(),
      onResult: (value) => result = value,
    );
    await _confirmConversion(tester, keepOriginal: false);
    expect(result?.convert, isTrue);
    expect(result?.keepOriginal, isFalse);
  });

  testWidgets('back returns false in compact light theme with larger text', (
    tester,
  ) async {
    LegacyPipelineConversionResult? result;
    await _mount(
      tester,
      graph: _fixture(),
      onResult: (value) => result = value,
      width: 390,
      textScale: 1.3,
      dark: false,
    );
    await tester.tap(find.text('Connections (1)'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final back = find
        .descendant(
          of: find.byType(LegacyPipelinePreviewPage),
          matching: find.byWidgetPredicate(
            (widget) => widget is Tooltip && widget.message == 'Back',
          ),
        )
        .hitTestable();
    expect(back, findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(result?.convert, isFalse);
    expect(tester.takeException(), isNull);
  });
}
