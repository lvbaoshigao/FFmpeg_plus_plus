import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/glass_panel.dart';
import 'package:ffmpegpp_gui/widgets/node_canvas_surface.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _artifacts = String.fromEnvironment('NODE_SURFACE_ARTIFACTS');

Future<ui.Image> _capture(WidgetTester tester, Finder finder) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(finder);
  return tester
      .runAsync(() => boundary.toImage(pixelRatio: 1))
      .then((image) => image!);
}

Future<void> _save(WidgetTester tester, ui.Image image, String name) async {
  if (_artifacts.isEmpty) return;
  await tester.runAsync(() async {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(_artifacts).createSync(recursive: true);
    File('$_artifacts/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Future<Color> _bodyPixel(
  WidgetTester tester,
  String id, {
  String? artifactName,
  Offset? sample,
}) async {
  final image = await _capture(
    tester,
    find
        .descendant(
          of: find.byKey(ValueKey('node-$id')),
          matching: find.byType(RepaintBoundary),
        )
        .first,
  );
  addTearDown(image.dispose);
  await _save(tester, image, artifactName ?? id);
  final rgba = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
  );
  final x = sample?.dx.toInt() ?? image.width ~/ 2;
  final y = sample?.dy.toInt() ?? image.height - 8;
  final offset = (y * image.width + x) * 4;
  return Color.fromARGB(
    rgba!.getUint8(offset + 3),
    rgba.getUint8(offset),
    rgba.getUint8(offset + 1),
    rgba.getUint8(offset + 2),
  );
}

class _EditorState extends AppState {
  void setCanvasBackground(String value) {
    config.canvasBg = value;
    notifyListeners();
  }
}

Future<_EditorState> _mountEditor(
  WidgetTester tester, {
  List<PipelineNode>? nodes,
  bool useThemeColor = false,
  Brightness brightness = Brightness.dark,
  String canvasBg = 'global',
  List<PipelineConnection>? connections,
  List<LogicBlock>? logicBlocks,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = _EditorState();
  addTearDown(state.dispose);
  state.config
    ..language = 'en'
    ..aiEnabled = false
    ..useThemeColor = useThemeColor
    ..nodeMiniMap = false
    ..canvasBg = canvasBg
    ..cardMaterial = CardMaterial.transparentLiquidGlass;
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: brightness == Brightness.dark
            ? AppTheme.dark(useThemeColor: useThemeColor)
            : AppTheme.light(useThemeColor: useThemeColor),
        home: RepaintBoundary(
          key: const ValueKey('node-qa-editor'),
          child: PipelineEditorPage(
            video: VideoFile(
              id: 'node-surface-regression',
              filename: 'Template',
            ),
            initialGraph: PipelineGraph(
              nodes:
                  nodes ??
                  [
                    PipelineNode(
                      id: 'source',
                      type: PipelineStepType.start,
                      x: 2900,
                      y: 3000,
                    ),
                    PipelineNode(
                      id: 'output',
                      type: PipelineStepType.output,
                      x: 3200,
                      y: 3000,
                    ),
                  ],
              connections: connections ?? [],
              logicBlocks: logicBlocks,
            ),
            onSave: (_) {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return state;
}

PipelineNode _pluginNode(String id, {int? customColor}) => PipelineNode(
  id: id,
  type: PipelineStepType.plugin,
  x: id == 'plugin-default' ? 2900 : 3200,
  y: 3120,
  params: {
    ...PipelineNode.pluginParams(
      pluginId: 'org.ffmpegpp.node-surface-test',
      pluginVersion: '1.0.0',
      definition: const PluginNodeDefinition(
        id: 'colored',
        name: 'Colored plugin',
        fun: '',
        isLogic: false,
        inputTypes: ['video'],
        outputType: 'video',
        defaultColor: '#10B981',
      ),
    ),
    'node_color': ?customColor,
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    final roboto = File(
      '/opt/flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
    ).readAsBytes().then(ByteData.sublistView);
    await (FontLoader('Roboto')..addFont(roboto)).load();
  });
  bool? previousMobile;
  const windowChannel = MethodChannel('window_manager');
  setUp(() {
    previousMobile = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (_) async => false);
  });
  tearDown(() {
    debugIsMobilePlatformOverride = previousMobile;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
  });

  for (final useThemeColor in [false, true]) {
    testWidgets(
      'source/output stay solid under glass with useThemeColor=$useThemeColor',
      (tester) async {
        await _mountEditor(tester, useThemeColor: useThemeColor);
        final source = await _bodyPixel(tester, 'source');
        final output = await _bodyPixel(tester, 'output');
        final editor = await _capture(
          tester,
          find.byKey(const ValueKey('node-qa-editor')),
        );
        addTearDown(editor.dispose);
        await _save(
          tester,
          editor,
          'editor-${useThemeColor ? 'tinted' : 'neutral'}',
        );
        final sourceFace = find.descendant(
          of: find.byKey(const ValueKey('node-source')),
          matching: find.byType(NodeCanvasSurface),
        );
        final sourceSize = tester.getSize(sourceFace);
        await tester.tap(sourceFace);
        await tester.pump();
        expect(tester.widget<NodeCanvasSurface>(sourceFace).selected, isTrue);
        expect(tester.getSize(sourceFace), sourceSize);
        expect((await _bodyPixel(tester, 'source')).a, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(source.a, 1, reason: 'Source body must obscure the canvas');
        expect(output.a, 1, reason: 'Output body must obscure the canvas');
      },
    );
  }

  testWidgets('explicit builtin and plugin colors survive clear material', (
    tester,
  ) async {
    final plugin = _pluginNode('plugin-default');
    final customPlugin = _pluginNode('plugin-custom', customColor: 0xFF3B82F6);
    expect(plugin.pluginUnavailableReason, isNotNull);
    expect(plugin.displayNodeColor, 0xFF10B981);
    expect(customPlugin.displayNodeColor, 0xFF3B82F6);
    await _mountEditor(
      tester,
      nodes: [
        PipelineNode(
          id: 'custom-source',
          type: PipelineStepType.start,
          x: 2900,
          y: 3000,
          params: {'node_color': 0xFFEF4444},
        ),
        plugin,
        customPlugin,
      ],
    );
    for (final entry in {
      'custom-source': const Color(0xFFEF4444),
      'plugin-default': const Color(0xFF10B981),
      'plugin-custom': const Color(0xFF3B82F6),
    }.entries) {
      final pixel = await _bodyPixel(tester, entry.key);
      expect(pixel.a, 1);
      expect(pixel.r, closeTo(entry.value.r, 0.01));
      expect(pixel.g, closeTo(entry.value.g, 0.01));
      expect(pixel.b, closeTo(entry.value.b, 0.01));
    }
    // Displaying a saved plugin color does not authorize unavailable execution.
    expect(plugin.pluginUnavailableReason, isNotNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  for (final brightness in Brightness.values) {
    testWidgets(
      'logic gates keep opaque default and custom colors in ${brightness.name}',
      (tester) async {
        final gates = [
          for (final gate in LogicGateType.values)
            PipelineNode(
              id: 'gate-${gate.name}',
              type: PipelineStepType.start,
              gateType: gate.name,
              x: 2850 + (gate.index % 5) * 110,
              y: 2960 + (gate.index ~/ 5) * 90,
              params: gate == LogicGateType.timeTrigger
                  ? {'node_color': 0x80FFFFFF}
                  : {},
            ),
        ];
        await _mountEditor(tester, nodes: gates, brightness: brightness);
        final scheme = Theme.of(tester.element(find.byType(PipelineEditorPage)))
            .colorScheme;
        for (final gate in gates) {
          final pixel = await _bodyPixel(
            tester,
            gate.id,
            artifactName: '${brightness.name}-${gate.id}',
            sample: const Offset(24, 4),
          );
          expect(pixel.a, 1);
          if (gate.displayNodeColor != null) {
            expect(pixel, const Color(0xFFFFFFFF));
          } else {
            expect(pixel, scheme.tertiaryContainer.withAlpha(255));
          }
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'group titles are opaque while expanded children remain visible in ${brightness.name}',
      (tester) async {
        await _mountEditor(
          tester,
          brightness: brightness,
          logicBlocks: [
            LogicBlock(
              id: 'expanded',
              type: LogicBlockType.group,
              childNodeIds: ['source'],
              x: 2870,
              y: 2960,
              width: 250,
              height: 130,
            ),
            LogicBlock(
              id: 'collapsed',
              type: LogicBlockType.loop,
              childNodeIds: ['output'],
              x: 3200,
              y: 2960,
              width: 260,
              height: 130,
              params: {'collapsed': true},
            ),
          ],
        );
        for (final entry in {
          'expanded': 'Group · 1 items',
          'collapsed': 'Loop x10',
        }.entries) {
          final title = find.descendant(
            of: find.byKey(ValueKey('block-${entry.key}')),
            matching: find.text(entry.value),
          );
          expect(title, findsOneWidget);
          final container = tester
              .element(title)
              .findAncestorWidgetOfExactType<Container>()!;
          expect((container.decoration! as BoxDecoration).color!.a, 1);
        }
        expect(find.byKey(const ValueKey('node-source')), findsOneWidget);
        expect(find.byKey(const ValueKey('node-output')), findsNothing);
        expect((await _bodyPixel(tester, 'source')).a, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'canvas background switches live and nodes remain solid in ${brightness.name}',
      (tester) async {
        final state = await _mountEditor(
          tester,
          brightness: brightness,
          nodes: [
            PipelineNode(
              id: 'source',
              type: PipelineStepType.start,
              x: 2900,
              y: 3000,
            ),
            PipelineNode(
              id: 'gate',
              type: PipelineStepType.start,
              gateType: 'and',
              x: 2900,
              y: 3150,
            ),
            PipelineNode(
              id: 'output',
              type: PipelineStepType.output,
              x: 3200,
              y: 3000,
            ),
          ],
          connections: [
            PipelineConnection(
              id: 'data',
              fromNodeId: 'source',
              toNodeId: 'output',
            ),
            PipelineConnection(
              id: 'control',
              fromNodeId: 'source',
              toNodeId: 'gate',
              kind: 'control',
            ),
          ],
        );
        final canvas = find.byKey(const ValueKey('node-canvas-material'));
        expect(
          find.descendant(of: canvas, matching: find.byType(GlassPanel)),
          findsNothing,
        );
        final underlay = tester.renderObject(canvas);
        for (final entry in {
          'white': Colors.white,
          'black': Colors.black,
          'gray': const Color(0xFF2B2B2B),
          'global': Colors.transparent,
        }.entries) {
          state.setCanvasBackground(entry.key);
          await tester.pump();
          expect(tester.renderObject(canvas), same(underlay));
          final painting = tester.widget<CustomPaint>(
            find
                .descendant(of: canvas, matching: find.byType(CustomPaint))
                .first,
          );
          final size = tester.getSize(canvas);
          final recorder = ui.PictureRecorder();
          painting.painter!.paint(Canvas(recorder), size);
          final picture = recorder.endRecording();
          final image = picture.toImageSync(
            size.width.ceil(),
            size.height.ceil(),
          );
          addTearDown(image.dispose);
          addTearDown(picture.dispose);
          final rgba = (await tester.runAsync(
            () => image.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
          ))!;
          var matches = 0;
          for (var y = 4; y < image.height - 4; y += 13) {
            for (var x = 4; x < image.width - 4; x += 17) {
              final offset = (y * image.width + x) * 4;
              final color = Color.fromARGB(
                rgba.getUint8(offset + 3),
                rgba.getUint8(offset),
                rgba.getUint8(offset + 1),
                rgba.getUint8(offset + 2),
              );
              if (color == entry.value) matches++;
            }
          }
          expect(
            matches,
            greaterThan(100),
            reason: '${entry.key} fills the whole viewport between grid lines',
          );
          expect((await _bodyPixel(tester, 'source')).a, 1);
          final editor = await _capture(
            tester,
            find.byKey(const ValueKey('node-qa-editor')),
          );
          addTearDown(editor.dispose);
          if (entry.key != 'global') {
            final rail = tester.getRect(
              find.byKey(const ValueKey('editor-canvas-tool-rail')),
            );
            final pixels = (await tester.runAsync(
              () =>
                  editor.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
            ))!;
            final offset =
                (rail.center.dy.toInt() * editor.width +
                    rail.left.toInt() +
                    4) *
                4;
            final background = Color.fromARGB(
              pixels.getUint8(offset + 3),
              pixels.getUint8(offset),
              pixels.getUint8(offset + 1),
              pixels.getUint8(offset + 2),
            );
            final foreground = Theme.of(
              tester.element(
                find.byKey(const ValueKey('editor-canvas-tool-rail')),
              ),
            ).colorScheme.onSurfaceVariant;
            final a = background.computeLuminance();
            final b = foreground.computeLuminance();
            final contrast = a > b
                ? (a + 0.05) / (b + 0.05)
                : (b + 0.05) / (a + 0.05);
            expect(
              contrast,
              greaterThanOrEqualTo(3),
              reason: 'Canvas tool icons retain 3:1 contrast on ${entry.key}',
            );
          }
          await _save(tester, editor, 'editor-${brightness.name}-${entry.key}');
          await _save(tester, image, 'canvas-${brightness.name}-${entry.key}');
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }
}
