import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/legacy_pipeline_preview_page.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _sourceId = '31e885dc-b0a1-4e29-b810-13461a67bb34';
const _processId = '58efefb1-658f-4f42-b89c-51eeb9b39264';
const _outputId = 'a731c64e-91e1-4a29-b4b2-ab0fc28ad812';
const _captureKey = ValueKey('legacy-preview-capture');
final _captureDirectory = Platform.environment['FFMPEGPP_LEGACY_CAPTURE_DIR'];
final _captureFont = Platform.environment['FFMPEGPP_UI_FONT_PATH'];

PipelineGraph _graph() => PipelineGraph(
  nodes: [
    PipelineNode(
      id: _sourceId,
      type: PipelineStepType.start,
      params: {
        'node_name': 'Source A',
        'path': '/media/源文件/holiday footage with a long file name.mp4',
        'metadata': {'preserve': true},
      },
    ),
    PipelineNode(
      id: _processId,
      type: PipelineStepType.avProcess,
      params: {'node_name': 'H.264 encode', 'codec': 'libx264', 'crf': 22},
    ),
    PipelineNode(
      id: _outputId,
      type: PipelineStepType.output,
      params: {'node_name': 'Save output', 'path': '/media/output/result.mp4'},
    ),
    for (var i = 4; i <= 23; i++)
      PipelineNode(
        id: 'legacy-empty-node-$i-34e86b75-162d-40e0-b841-45122a10e84a',
        type: PipelineStepType.clip,
      ),
    PipelineNode(
      id: 'legacy-gate-node',
      type: PipelineStepType.start,
      gateType: 'and',
    ),
  ],
  connections: [
    PipelineConnection(
      id: 'media-edge',
      fromNodeId: _sourceId,
      toNodeId: _processId,
    ),
    PipelineConnection(
      id: 'control-edge',
      fromNodeId: 'legacy-gate-node',
      toNodeId: _processId,
      kind: 'control',
    ),
  ],
  logicBlocks: [
    LogicBlock(
      id: 'loop-block',
      type: LogicBlockType.loop,
      name: 'Three passes',
      childNodeIds: [_sourceId, _processId, _outputId],
      params: {'count': 3},
    ),
  ],
);

ThemeData _theme(Brightness brightness) {
  final fontFamily = _captureFont == null ? '' : 'LegacyPreviewVerification';
  return brightness == Brightness.dark
      ? AppTheme.dark(fontFamily: fontFamily)
      : AppTheme.light(fontFamily: fontFamily);
}

Future<void> _capture(WidgetTester tester, String name) async {
  final outputDirectory = _captureDirectory;
  if (outputDirectory == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final directory = await Directory(outputDirectory).create(recursive: true);
    await File('${directory.path}/$name')
        .writeAsBytes(bytes!.buffer.asUint8List());
  });
  await tester.pump();
}

Future<void> _mount(
  WidgetTester tester,
  PipelineGraph graph, {
  Size size = const Size(1440, 900),
  double scale = 1,
  String language = 'en',
  Brightness brightness = Brightness.light,
  String description = '',
  bool showKeepOriginal = true,
  ValueChanged<LegacyPipelineConversionResult?>? onResult,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final state = AppState();
  state.config
    ..language = language
    ..cardStyle = 'theme'
    ..cardMaterial = CardMaterial.solid
    ..disableAnimations = true;
  addTearDown(state.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: _theme(brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: RepaintBoundary(
            key: _captureKey,
            child: ColoredBox(
              color: _theme(brightness).scaffoldBackgroundColor,
              child: child!,
            ),
          ),
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  final result =
                      await Navigator.push<LegacyPipelineConversionResult>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => LegacyPipelinePreviewPage(
                            graph: graph,
                            name: language == 'zh' ? '视频批处理 · 旧版配置' : 'Batch video processing · Legacy configuration',
                            description: description,
                            showKeepOriginal: showKeepOriginal,
                          ),
                        ),
                      );
                  onResult?.call(result);
                },
                child: const Text('Open preview'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open preview'));
  await tester.pumpAndSettle();
}

Future<void> _selectTab(WidgetTester tester, String label) async {
  final tab = find.text(label);
  await tester.ensureVisible(tab);
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    final fontPath = _captureFont;
    if (fontPath == null) return;
    for (final family in ['LegacyPreviewVerification', 'monospace']) {
      final loader = FontLoader(family)
        ..addFont(File(fontPath).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });

  testWidgets(
    'desktop preview fits multiple nodes and discloses raw details on demand',
    (tester) async {
      final graph = _graph();
      final before = jsonEncode(graph.toJson());
      await _mount(tester, graph);

      final summary = find.text('Legacy config · Read-only preview');
      expect(find.textContaining('Browse nodes, connections'), findsNothing);
      await tester.tap(summary);
      await tester.pumpAndSettle();
      expect(find.textContaining('Browse nodes, connections'), findsOneWidget);
      await tester.tap(summary);
      await tester.pumpAndSettle();

      final source = find.text('1. Source A · Source');
      final process = find.text('2. H.264 encode · AV Process');
      final output = find.text('3. Save output · Output');
      expect(source.hitTestable(), findsOneWidget);
      expect(process.hitTestable(), findsOneWidget);
      expect(output.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(process).dy, tester.getTopLeft(source).dy);
      expect(
        tester.getTopLeft(output).dx,
        greaterThan(tester.getTopLeft(process).dx),
      );
      expect(find.text('ID: $_sourceId'), findsNothing);
      expect(find.text('Parameters (raw values)'), findsNothing);
      expect(find.text('{}'), findsNothing);
      expect(find.text('24. AND').hitTestable(), findsOneWidget);
      await _capture(tester, 'desktop-light-nodes.png');

      await tester.tap(source);
      await tester.pumpAndSettle();
      expect(find.text('ID: $_sourceId'), findsOneWidget);
      expect(find.textContaining('holiday footage'), findsOneWidget);
      expect(find.text('Parameters (raw values)'), findsOneWidget);
      expect(find.text('ID: $_processId'), findsNothing);
      await _capture(tester, 'desktop-light-node-details.png');

      await _selectTab(tester, 'Connections (2)');
      await _selectTab(tester, 'Nodes (24)');
      expect(find.text('ID: $_sourceId'), findsOneWidget);
      await tester.tap(source);
      await tester.pumpAndSettle();
      expect(find.text('ID: $_sourceId'), findsNothing);
      expect(jsonEncode(graph.toJson()), before);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'connections and logic blocks keep readable relationships and original details',
    (tester) async {
      final graph = _graph();
      final before = jsonEncode(graph.toJson());
      await _mount(tester, graph, brightness: Brightness.dark);
      await _selectTab(tester, 'Connections (2)');
      expect(
        find.text('1. Source A · Source → 2. H.264 encode · AV Process'),
        findsOneWidget,
      );
      expect(find.text('2. Logic control flow'), findsOneWidget);
      expect(find.text('ID: media-edge'), findsNothing);
      await _capture(tester, 'desktop-dark-connections.png');
      await tester.tap(find.text('1. Media data flow'));
      await tester.pumpAndSettle();
      expect(find.text('ID: media-edge'), findsOneWidget);
      expect(find.text('From: Source A · Source ($_sourceId)'), findsOneWidget);
      expect(
        find.text('To: H.264 encode · AV Process ($_processId)'),
        findsOneWidget,
      );

      await _selectTab(tester, 'Logic blocks (1)');
      expect(find.text('1. Loop · Three passes'), findsOneWidget);
      expect(find.text('3 child nodes · 1 parameter'), findsOneWidget);
      expect(find.text('ID: loop-block'), findsNothing);
      await tester.tap(find.text('1. Loop · Three passes'));
      await tester.pumpAndSettle();
      expect(find.text('ID: loop-block'), findsOneWidget);
      expect(find.textContaining('Child nodes: Source A'), findsOneWidget);
      expect(find.textContaining('"count": 3'), findsOneWidget);
      await _capture(tester, 'desktop-dark-block-details.png');
      expect(jsonEncode(graph.toJson()), before);
      expect(tester.takeException(), isNull);
    },
  );

  for (final scenario in [
    (
      size: const Size(375, 812),
      scale: 1.0,
      language: 'zh',
      brightness: Brightness.light,
    ),
    (
      size: const Size(320, 760),
      scale: 2.0,
      language: 'en',
      brightness: Brightness.dark,
    ),
    (
      size: const Size(760, 390),
      scale: 1.0,
      language: 'en',
      brightness: Brightness.dark,
    ),
    (
      size: const Size(900, 700),
      scale: 1.5,
      language: 'zh',
      brightness: Brightness.dark,
    ),
  ]) {
    testWidgets(
      'adaptive preview remains usable at ${scenario.size} / ${scenario.scale}x / ${scenario.language}',
      (tester) async {
        final graph = _graph();
        graph.nodes.first.params['long_path'] =
            '/media/${'unbrokenfilename' * 16}.mp4';
        final before = jsonEncode(graph.toJson());
        LegacyPipelineConversionResult? result;
        await _mount(
          tester,
          graph,
          onResult: (value) => result = value,
          size: scenario.size,
          scale: scenario.scale,
          language: scenario.language,
          brightness: scenario.brightness,
          description: scenario.language == 'zh'
              ? '用于批量处理长文件名和多种视频格式的旧版配置，展开可查看完整说明。'
              : 'A legacy configuration with a long description for checking responsive layout and access to the full description.',
        );
        final zh = scenario.language == 'zh';
        if (scenario.size.width < 600) {
          expect(
            find.text(zh ? '只读预览' : 'Read-only').hitTestable(),
            findsOneWidget,
          );
        }
        final source = find.text(
          zh ? '1. Source A · 源文件' : '1. Source A · Source',
        );
        expect(source.hitTestable(), findsOneWidget);
        expect(
          find.byKey(const ValueKey('legacy-preview-convert')).hitTestable(),
          findsOneWidget,
        );
        if (scenario.size.width < 600) {
          final process = find.text(
            zh ? '2. H.264 encode · 音视频处理' : '2. H.264 encode · AV Process',
          );
          expect(
            tester.getTopLeft(process).dy,
            greaterThan(tester.getTopLeft(source).dy),
          );
        }
        await _capture(
          tester,
          'adaptive-${scenario.size.width.toInt()}-${scenario.scale}x-${scenario.language}.png',
        );
        await tester.tap(source);
        await tester.pumpAndSettle();
        expect(find.text('ID: $_sourceId'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _selectTab(tester, zh ? '连线 (2)' : 'Connections (2)');
        expect(
          find.text(zh ? '1. 媒体数据流' : '1. Media data flow').hitTestable(),
          findsOneWidget,
        );
        await _selectTab(tester, zh ? '逻辑块 (1)' : 'Logic blocks (1)');
        expect(
          find
              .text(zh ? '1. 循环 · Three passes' : '1. Loop · Three passes')
              .hitTestable(),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('legacy-preview-convert')));
        await tester.pumpAndSettle();
        final confirm = find.byKey(const ValueKey('legacy-convert-confirm'));
        await tester.ensureVisible(confirm);
        await tester.pumpAndSettle();
        expect(confirm.hitTestable(), findsOneWidget);
        if (scenario.size.width == 320) {
          await _capture(tester, 'adaptive-320-2x-convert.png');
        }
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(result?.convert, isTrue);
        expect(result?.keepOriginal, isTrue);
        expect(find.text('Open preview'), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(jsonEncode(graph.toJson()), before);
      },
    );
  }

  testWidgets(
    'wide preview aligns actions with content and preserves long names through resizing',
    (tester) async {
      final graph = _graph();
      final names = [
        'Source with a very long name ${'unbrokenfilename' * 8}',
        '超长编码节点名称 ${'保持完整说明和参数' * 12}',
        'Output for multiple projects ${'scene_2026_' * 12}',
      ];
      for (var i = 0; i < names.length; i++) {
        graph.nodes[i].params['node_name'] = names[i];
      }
      final before = jsonEncode(graph.toJson());
      await _mount(tester, graph, size: const Size(2400, 1000));
      final source = find.text('1. ${names[0]} · Source');
      final process = find.text('2. ${names[1]} · AV Process');
      final output = find.text('3. ${names[2]} · Output');
      Finder tile(Finder title) =>
          find.ancestor(of: title, matching: find.byType(ExpansionTile));
      final firstBounds = tester.getRect(tile(source));
      final lastBounds = tester.getRect(tile(output));
      expect(firstBounds.left, greaterThan(200));
      expect(firstBounds.left, closeTo(2400 - lastBounds.right, 1));
      expect(tester.getRect(tile(process)).top, firstBounds.top);
      expect(lastBounds.top, firstBounds.top);
      final convertBounds = tester.getRect(
        find.byKey(const ValueKey('legacy-preview-convert')),
      );
      expect(convertBounds.right, closeTo(lastBounds.right, 1));
      await _capture(tester, 'wide-2400-long-names.png');
      await tester.tap(process);
      await tester.pumpAndSettle();
      expect(find.text('Name: ${names[1]} · AV Process'), findsOneWidget);
      expect(find.text('ID: $_processId'), findsOneWidget);

      tester.view.physicalSize = const Size(375, 812);
      await tester.pumpAndSettle();
      expect(find.text('ID: $_processId'), findsOneWidget);
      expect(find.text('ID: $_sourceId'), findsNothing);
      expect(
        tester.getTopLeft(process).dy,
        greaterThan(tester.getTopLeft(source).dy),
      );
      expect(
        find.byKey(const ValueKey('legacy-preview-convert')).hitTestable(),
        findsOneWidget,
      );
      expect(jsonEncode(graph.toJson()), before);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('back returns the cancelled result', (tester) async {
    LegacyPipelineConversionResult? result;
    await _mount(tester, _graph(), onResult: (value) => result = value);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Open preview'), findsOneWidget);
    expect(result?.convert, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty graphs keep all sections and conversion accessible', (
    tester,
  ) async {
    await _mount(tester, PipelineGraph(), size: const Size(375, 700));
    expect(find.text('No nodes'), findsOneWidget);
    await _selectTab(tester, 'Connections (0)');
    expect(find.text('No connections'), findsOneWidget);
    await _selectTab(tester, 'Logic blocks (0)');
    expect(find.text('No logic blocks'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('legacy-preview-convert')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cancel conversion stays in preview and close returns cancelled',
    (tester) async {
      final graph = _graph();
      final before = jsonEncode(graph.toJson());
      LegacyPipelineConversionResult? result;
      await _mount(tester, graph, onResult: (value) => result = value);
      await tester.tap(find.byKey(const ValueKey('legacy-preview-convert')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(LegacyPipelinePreviewPage), findsOneWidget);
      expect(result, isNull);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Close'));
      await tester.pumpAndSettle();
      expect(find.text('Open preview'), findsOneWidget);
      expect(result?.convert, isFalse);
      expect(jsonEncode(graph.toJson()), before);
      expect(tester.takeException(), isNull);
    },
  );

  for (final keepOriginal in [true, false]) {
    testWidgets(
      'conversion returns explicit keep original choice: $keepOriginal',
      (tester) async {
        final graph = _graph();
        final before = jsonEncode(graph.toJson());
        LegacyPipelineConversionResult? result;
        await _mount(tester, graph, onResult: (value) => result = value);
        await tester.tap(find.byKey(const ValueKey('legacy-preview-convert')));
        await tester.pumpAndSettle();
        final checkbox = find.byKey(
          const ValueKey('legacy-convert-keep-original'),
        );
        expect(tester.widget<CheckboxListTile>(checkbox).value, isTrue);
        if (!keepOriginal) {
          await tester.tap(checkbox);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byKey(const ValueKey('legacy-convert-confirm')));
        await tester.pumpAndSettle();
        expect(result?.convert, isTrue);
        expect(result?.keepOriginal, keepOriginal);
        expect(jsonEncode(graph.toJson()), before);
        expect(find.text('Open preview'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'conversion without an owned original omits the keep original option',
    (tester) async {
      LegacyPipelineConversionResult? result;
      await _mount(
        tester,
        _graph(),
        showKeepOriginal: false,
        onResult: (value) => result = value,
      );
      await tester.tap(find.byKey(const ValueKey('legacy-preview-convert')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('legacy-convert-keep-original')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('legacy-convert-confirm')));
      await tester.pumpAndSettle();
      expect(result?.convert, isTrue);
      expect(result?.keepOriginal, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
