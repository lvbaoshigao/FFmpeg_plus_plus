import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/pipeline_autosave.dart';
import 'package:ffmpegpp_gui/services/thumbnail_service.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _MemoryConfig extends ConfigService {
  final _config = AppConfig()
    ..language = 'en'
    ..aiEnabled = false
    ..autosaveEnabled = true
    ..nodeMiniMap = false
    ..glassEffect = 'gray';

  @override
  AppConfig get config => _config;

  @override
  Future<void> update(AppConfig Function(AppConfig) transform) async {
    transform(_config);
  }

  @override
  Future<void> flush() async {}

  @override
  void dispose() {}
}

class _RecordingState extends AppState {
  final _memoryConfig = _MemoryConfig();
  PipelineGraph? currentGraph;
  final files = <String, VideoFile>{};

  @override
  VideoFile? videoById(String id) => files[id];

  @override
  ConfigService get configService => _memoryConfig;

  @override
  void setCurrentPipeline(PipelineGraph? graph) {
    currentGraph = graph;
    super.setCurrentPipeline(graph);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const windowChannel = MethodChannel('window_manager');
  late Directory temporary;
  late File thumbnail;
  late String source;
  late _RecordingState state;
  bool? oldMobile;

  setUp(() async {
    oldMobile = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
    temporary = await Directory.systemTemp.createTemp('editor_draft_recovery_');
    PipelineAutosave.directoryOverride = Directory('${temporary.path}/drafts');
    source = '${temporary.path}/source.mp4';
    thumbnail = File(
      '${Directory.systemTemp.path}/ffmpegpp_thumb_'
      '${ThumbnailService.stableHash(source)}.jpg',
    );
    await File('rele/icon.png').copy(thumbnail.path);
    state = _RecordingState();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (_) async => false);
  });

  tearDown(() async {
    state.dispose();
    PipelineAutosave.directoryOverride = null;
    PipelineAutosave.writeOverride = null;
    debugIsMobilePlatformOverride = oldMobile;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
    await thumbnail.delete();
    await temporary.delete(recursive: true);
  });

  PipelineGraph savedGraph() => PipelineGraph(
    nodes: [PipelineNode(id: 'recovered-start', type: PipelineStepType.start)],
  );

  Future<void> openEditor(WidgetTester tester, {
    bool container = false,
    bool template = false,
    String documentId = 'stable-template',
    FutureOr<void> Function(PipelineGraph)? onSave,
  }) {
    final video = VideoFile(
      id: 'new-import-id',
      filepath: template ? '' : source,
      filename: 'source.mp4',
    );
    state.files[video.id] = video;
    return tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.dark(glassEffect: 'gray'),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: PipelineEditorPage(
            video: video,
            documentId: template ? documentId : null,
            containerInfo: container
                ? (
                    name: 'Legacy collection',
                    fileCount: 1,
                    typeCounts: <MediaType, int>{MediaType.video: 1},
                    fileIds: <String>[video.id],
                  )
                : null,
            onSave: onSave ?? (_) {},
          ),
        ),
      ),
    );
  }

  testWidgets('a reimported file restores its draft and publishes the canvas', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final oldKey = PipelineAutosave.keyForVideo(
        source,
        fallbackId: 'old-import-id',
      );
      await PipelineAutosave.save(oldKey, savedGraph().toJson());
      await openEditor(tester);
      expect(
        state.currentGraph,
        isNotNull,
        reason: 'The initial canvas is available before the first edit.',
      );
      await PipelineAutosave.load(oldKey);
      await tester.pump();
      expect(state.mcpOnListNodes!().map((node) => node['id']), [
        'recovered-start',
      ]);
      expect(state.currentGraph!.nodes.single.id, 'recovered-start');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets('template document drafts restore metadata and undo keeps the document', (tester) async {
    await tester.runAsync(() async {
      final draft = savedGraph()..extraFields.addAll({
        'documentId': 'stable-template', 'vendor': {'revision': 9},
      });
      await PipelineAutosave.save('document:stable-template', draft.toJson());
      await openEditor(tester, template: true);
      await PipelineAutosave.load('document:stable-template');
      await tester.pump();
      expect(state.currentGraph!.nodes.single.id, 'recovered-start');
      state.mcpOnAddNode!('audioVolume', 0, 0);
      state.mcpOnUndo!();
      expect(state.currentGraph!.toJson(), draft.toJson());
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets('asynchronous save freezes incomplete documents and clears draft only after commit', (tester) async {
    await tester.runAsync(() async {
      const key = 'document:stable-template';
      await PipelineAutosave.save(key, savedGraph().toJson());
      final committed = Completer<void>();
      PipelineGraph? snapshot;
      var calls = 0;
      await openEditor(tester, template: true, onSave: (graph) async {
        calls++;
        snapshot = graph;
        await committed.future;
      });
      await PipelineAutosave.load(key);
      await tester.pump();
      final pending = Future<void>.sync(() => state.mcpOnSave!());
      expect(calls, 1);
      expect(snapshot!.nodes.single.id, 'recovered-start');
      expect(snapshot!.nodes, isNot(same(state.currentGraph!.nodes)));
      expect(await PipelineAutosave.load(key), isNotNull);
      await expectLater(Future<void>.sync(() => state.mcpOnSave!()), throwsStateError);
      expect(() => state.mcpOnAddNode!('audioVolume', 0, 0), throwsStateError);
      expect(calls, 1);
      committed.complete();
      await pending;
      expect(await PipelineAutosave.load(key), isNull);
      expect(find.byType(PipelineEditorPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets('failed asynchronous save retains editable graph metadata and recoverable draft', (tester) async {
    await tester.runAsync(() async {
      const key = 'document:stable-template';
      final draft = savedGraph()..extraFields['vendor'] = {'keep': true};
      await PipelineAutosave.save(key, draft.toJson());
      final commit = Completer<void>();
      await openEditor(tester, template: true, onSave: (_) => commit.future);
      await PipelineAutosave.load(key);
      await tester.pump();
      final saving = Future<void>.sync(() => state.mcpOnSave!());
      final expectedFailure = expectLater(saving, throwsA(isA<FileSystemException>()));
      commit.completeError(const FileSystemException('disk full'));
      await expectedFailure;
      await tester.pump();
      expect(find.byType(PipelineEditorPage), findsOneWidget);
      expect(state.currentGraph!.toJson(), draft.toJson());
      expect(await PipelineAutosave.load(key), draft.toJson());
      expect(find.textContaining('Save failed'), findsOneWidget);
      state.mcpOnAddNode!('audioVolume', 0, 0);
      expect(state.currentGraph!.nodes, hasLength(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  for (final container in [false, true]) {
    testWidgets(
      'old safe-name ${container ? 'container' : 'video'} drafts remain recoverable',
      (tester) async {
        await tester.runAsync(() async {
          final legacyKey = container
              ? 'container:Legacy collection:new-import-id'
              : 'video:new-import-id';
          final directory = PipelineAutosave.directoryOverride!;
          await directory.create(recursive: true);
          final safe = legacyKey.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
          final oldFile = File('${directory.path}/draft_$safe.json');
          await oldFile.writeAsString(
            jsonEncode({'key': legacyKey, 'graph': savedGraph().toJson()}),
          );
          await openEditor(tester, container: container);
          for (var attempt = 0; attempt < 100; attempt++) {
            await tester.pump();
            if (state.mcpOnListNodes!().any(
              (node) => node['id'] == 'recovered-start',
            )) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(state.currentGraph!.nodes.single.id, 'recovered-start');
          final videoKey = PipelineAutosave.keyForVideo(
            source,
            fallbackId: 'new-import-id',
          );
          final stableKey = container
              ? PipelineAutosave.keyForContainer('Legacy collection', [
                  videoKey,
                ])
              : videoKey;
          expect(await PipelineAutosave.load(stableKey), savedGraph().toJson());
          expect(
            await oldFile.exists(),
            isTrue,
            reason:
                'Keep the original until explicit cleanup in case promotion fails.',
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        });
      },
    );
  }

  for (final action in ['edit', 'save']) {
    testWidgets('a late draft read cannot replace a later $action', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final key = PipelineAutosave.keyForVideo(
          source,
          fallbackId: 'old-import-id',
        );
        final writeStarted = Completer<void>();
        final releaseWrite = Completer<void>();
        PipelineAutosave.writeOverride = (file, contents) async {
          if (!writeStarted.isCompleted) writeStarted.complete();
          await releaseWrite.future;
          await file.writeAsString(contents);
        };
        final pendingSave = PipelineAutosave.save(key, savedGraph().toJson());
        await writeStarted.future;
        await openEditor(tester);
        final editedId = action == 'edit'
            ? state.mcpOnAddNode!('audioVolume', 0, 0)
            : null;
        final saving = action == 'save'
            ? Future<void>.sync(() => state.mcpOnSave!())
            : null;
        releaseWrite.complete();
        await pendingSave;
        await saving;
        await PipelineAutosave.load(key);
        await tester.pump();
        final ids = state.mcpOnListNodes!().map((node) => node['id']).toList();
        expect(ids, isNot(contains('recovered-start')));
        if (editedId != null) {
          expect(ids, contains(editedId));
          expect(
            state.currentGraph!.nodes.any((node) => node.id == editedId),
            isTrue,
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    });
  }
}
