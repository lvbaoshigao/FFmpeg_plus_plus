import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/quick_config_storage.dart';
import 'package:ffmpegpp_gui/services/saved_config_application.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _LibraryConfig extends ConfigService {
  _LibraryConfig(this.entries);

  final List<Map<String, dynamic>> entries;

  @override
  Future<List<Map<String, dynamic>>> loadLibrary() async => entries;
}

class _LibraryState extends AppState {
  _LibraryState(List<Map<String, dynamic>> entries)
    : settings = _LibraryConfig(entries);

  final _LibraryConfig settings;

  @override
  ConfigService get configService => settings;
}

PipelineGraph _graph() => PipelineGraph(
  nodes: [
    PipelineNode(
      id: 'source',
      type: PipelineStepType.start,
      params: {'file_media_type': 'image'},
    ),
    PipelineNode(id: 'output', type: PipelineStepType.output),
  ],
  connections: [
    PipelineConnection(
      id: 'connection',
      fromNodeId: 'source',
      toNodeId: 'output',
    ),
  ],
);

void main() {
  test(
    'apply choices exclude old node formats and retain v2 and quick JSON',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'saved-format-filter-',
      );
      final previousDirectory = QuickConfigStorage.directoryOverride;
      QuickConfigStorage.directoryOverride = directory;
      final graph = _graph().toJson();
      final state = _LibraryState([
        {'name': 'Legacy node', 'format': 'legacy', 'graph': graph},
        {'name': 'Unmarked historical node', 'graph': graph},
        {'name': 'New node', 'format': 'v2', 'graph': graph},
      ]);
      addTearDown(() async {
        state.dispose();
        QuickConfigStorage.directoryOverride = previousDirectory;
        await directory.delete(recursive: true);
      });
      await QuickConfigStorage.save(
        QuickConfig(
          id: 'quick-json',
          name: 'Quick JSON',
          fileType: QuickFileType.image,
          nodes: [
            PipelineNode(id: 'convert', type: PipelineStepType.imageConvert),
          ],
        ),
      );

      final choices = await loadSavedConfigChoices(state);

      expect(choices.map((choice) => choice.name), ['New node', 'Quick JSON']);
      expect(choices.first.graph, isNotNull);
      expect(choices.last.quick?.id, 'quick-json');
      expect(
        choices.last.quick?.nodes?.single.type,
        PipelineStepType.imageConvert,
      );
      expect(state.settings.entries, hasLength(3));
    },
  );

  for (final language in ['zh', 'en']) {
    testWidgets('empty apply menu explains legacy conversion in $language', (
      tester,
    ) async {
      final state = _LibraryState([])..config.language = language;
      addTearDown(state.dispose);
      final file = VideoFile.fromFilepath('/tmp/target.png');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showApplySavedConfig(
                  context,
                  state,
                  file,
                  loadChoices: () async => [],
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(
          language == 'en' ? 'convert a legacy preset' : '将旧版配置转换为新版副本',
        ),
        findsOneWidget,
      );
      expect(state.tasks, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
