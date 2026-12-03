import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/detached_window_page.dart';
import 'package:ffmpegpp_gui/pages/quick_config_page.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/media_compress_step_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Future<void> _select(WidgetTester tester, String current, String next) async {
  await tester.tap(find.text(current).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(next).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'selects media and compression level without promising a fixed ratio',
    (tester) async {
      final node = PipelineNode(
        id: 'compress',
        type: PipelineStepType.mediaCompress,
      );
      var changes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaCompressStepEditor(
              node: node,
              onChanged: () => changes++,
            ),
          ),
        ),
      );
      expect(find.text('媒体类型（必选）'), findsOneWidget);
      expect(find.text('均衡（推荐）'), findsOneWidget);
      expect(find.textContaining('保持当前输入文件的格式和扩展名'), findsOneWidget);
      expect(find.textContaining('不保证固定压缩率'), findsOneWidget);
      expect(find.textContaining('保留原文件内容'), findsOneWidget);
      await _select(tester, '请选择', '音频');
      expect(node.mediaKind, MediaType.audio);
      expect(node.params['level'], 'balanced');
      await _select(tester, '均衡（推荐）', '强力');
      expect(node.params['level'], 'strong');
      expect(find.textContaining('可能降低清晰度或音质'), findsOneWidget);
      await _select(tester, '音频', '图片');
      expect(node.mediaKind, MediaType.image);
      expect(node.params['level'], 'strong');
      expect(changes, 3);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'detached editor submits the chosen level and media type to its host',
    (tester) async {
      final calls = <({String method, Map<String, dynamic> args})>[];
      final store = PanelWindowStore(
        const DetachedWindowArgs(panel: DetachedPanel.properties, lang: 'en'),
        send: (method, [args]) async {
          calls.add((
            method: method,
            args: Map<String, dynamic>.from(args ?? {}),
          ));
          return true;
        },
      );
      addTearDown(store.dispose);
      final node = PipelineNode(
        id: 'selected-compress',
        type: PipelineStepType.mediaCompress,
        params: {'media_type': 'video'},
      );
      store.hydrate({
        'config': (AppConfig()..language = 'en').toJson(),
        'video': {'fileMediaType': 'video'},
        'selection': node.toJson(),
      });
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: store.app,
          child: MaterialApp(
            home: Scaffold(
              body: buildDetachedNodeEditor(store, store.selected!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MediaCompressStepEditor), findsOneWidget);
      await _select(tester, 'Balanced (recommended)', 'Light');
      expect(calls, hasLength(1));
      expect(calls.single.method, PanelMethod.setParams);
      expect(calls.single.args['nodeId'], 'selected-compress');
      expect(calls.single.args['params'], {
        'level': 'light',
        'media_type': 'video',
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'quick configuration edits and saves the shared compression editor',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = AppState();
      addTearDown(app.dispose);
      QuickConfig? saved;
      final config = QuickConfig(
        id: 'quick',
        fileType: QuickFileType.audio,
        nodes: [
          PipelineNode(
            id: 'compress',
            type: PipelineStepType.mediaCompress,
            params: {'media_type': 'audio'},
          ),
        ],
      );
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<QuickConfig>(
                    context: context,
                    builder: (_) => QuickConfigPage(
                      config: config,
                      isZh: false,
                      onSave: (value) async => saved = value,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('quick_next')));
      await tester.pumpAndSettle();
      expect(find.byType(MediaCompressStepEditor), findsOneWidget);
      await _select(tester, 'Balanced (recommended)', 'Strong');
      await tester.tap(find.byKey(const ValueKey('quick_save')));
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.nodes!.single.params, {
        'media_type': 'audio',
        'level': 'strong',
      });
      expect(config.nodes!.single.params['level'], 'balanced');
      expect(tester.takeException(), isNull);
    },
  );
}
