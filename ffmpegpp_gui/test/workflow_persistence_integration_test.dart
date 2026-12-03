import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/graph_executor.dart';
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
  final memoryConfig = _MemoryConfig();
  PipelineGraph? currentGraph;

  @override
  ConfigService get configService => memoryConfig;

  @override
  void setCurrentPipeline(PipelineGraph? graph) {
    currentGraph = graph;
    super.setCurrentPipeline(graph);
  }
}

class _EditorHost extends StatelessWidget {
  const _EditorHost({
    required this.video,
    required this.graph,
    required this.documentId,
    required this.onSave,
  });

  final VideoFile video;
  final PipelineGraph graph;
  final String documentId;
  final Future<void> Function(PipelineGraph) onSave;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: FilledButton(
        key: const ValueKey('open-workflow-editor'),
        onPressed: () => Navigator.of(context).push<void>(
          PageRouteBuilder<void>(
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
            pageBuilder: (context, animation, secondaryAnimation) =>
                PipelineEditorPage(
                  video: video,
                  initialGraph: graph,
                  documentId: documentId,
                  onSave: onSave,
                ),
          ),
        ),
        child: const Text('Open editor'),
      ),
    ),
  );
}

PipelineGraph _graph({
  required String documentId,
  required String nodeId,
  Map<String, dynamic> extraFields = const {},
}) => PipelineGraph(
  nodes: [PipelineNode(id: nodeId, type: PipelineStepType.start, params: {})],
  extraFields: {'documentId': documentId, ...extraFields},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const windowChannel = MethodChannel('window_manager');
  late Directory temporary;
  late File thumbnail;
  late _RecordingState state;
  bool? oldMobile;

  setUp(() async {
    oldMobile = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = false;
    temporary = await Directory.systemTemp.createTemp('workflow_persistence_');
    PipelineAutosave.directoryOverride = Directory('${temporary.path}/drafts');
    PipelineAutosave.writeOverride = null;
    state = _RecordingState();
    final thumbnailHash = ThumbnailService.stableHash('');
    thumbnail = File(
      '${Directory.systemTemp.path}/ffmpegpp_thumb_$thumbnailHash.jpg',
    );
    if (await thumbnail.exists()) await thumbnail.delete();
    await File('rele/icon.png').copy(thumbnail.path);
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
    if (await thumbnail.exists()) await thumbnail.delete();
    await temporary.delete(recursive: true);
  });

  Future<void> pumpUntil(WidgetTester tester, bool Function() ready) async {
    for (var attempt = 0; attempt < 50; attempt++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (ready()) return;
      // Let real filesystem operations settle without an unbounded pumpAndSettle.
      await Future<void>.delayed(const Duration(milliseconds: 8));
    }
    expect(
      ready(),
      isTrue,
      reason: 'condition should settle within the bounded pump loop',
    );
  }

  Future<void> openEditor(
    WidgetTester tester, {
    required PipelineGraph graph,
    required String documentId,
    required Future<void> Function(PipelineGraph) onSave,
  }) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final video = VideoFile(
      id: 'template-source',
      filepath: '',
      filename: 'Untitled workflow',
      pipelineGraph: graph,
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.dark(glassEffect: 'gray'),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: _EditorHost(
            video: video,
            graph: graph,
            documentId: documentId,
            onSave: onSave,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-workflow-editor')));
    await tester.pump();
    await pumpUntil(
      tester,
      () => find.byType(PipelineEditorPage).evaluate().isNotEmpty,
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('editor-desktop-save')).hitTestable(),
      findsOneWidget,
    );
  }

  Future<void> saveDraft(String key, PipelineGraph graph) =>
      PipelineAutosave.save(key, graph.toJson());

  Future<Map<String, dynamic>?> loadDraft(String key) =>
      PipelineAutosave.load(key);

  testWidgets(
    'successful async save waits, blocks edits, then clears its draft',
    (tester) async {
      await tester.runAsync(() async {
        const documentId = 'document-generation-42';
        const key = 'document:document-generation-42';
        final graph = _graph(
          documentId: documentId,
          nodeId: 'incomplete-start',
          extraFields: {
            'publisher_metadata': {'keep': true, 'revision': 8},
          },
        );
        final started = Completer<void>();
        final release = Completer<void>();
        PipelineGraph? committed;

        await openEditor(
          tester,
          graph: graph,
          documentId: documentId,
          onSave: (snapshot) {
            committed = snapshot.deepCopy();
            if (!started.isCompleted) started.complete();
            return release.future;
          },
        );
        await saveDraft(key, graph);

        await tester.tap(find.byKey(const ValueKey('editor-desktop-save')));
        await tester.pump();
        await started.future.timeout(const Duration(seconds: 5));
        expect(find.byType(PipelineEditorPage), findsOneWidget);
        expect(
          () => state.mcpOnAddNode!('audioVolume', 0, 0),
          throwsA(isA<StateError>()),
          reason: 'edits are blocked while the older persistence snapshot is in flight',
        );
        expect(
          await loadDraft(key),
          isNotNull,
          reason: 'do not clear recoverable data before commit succeeds',
        );
        expect(committed!.extraFields['publisher_metadata'], {
          'keep': true,
          'revision': 8,
        });
        expect(committed!.nodes.single.id, 'incomplete-start');
        expect(
          GraphExecutor.validateDocument(committed!),
          isEmpty,
          reason: 'an incomplete but structurally valid draft is persistable',
        );

        release.complete();
        await pumpUntil(
          tester,
          () => find.byType(PipelineEditorPage).evaluate().isEmpty,
        );
        expect(
          find.byKey(const ValueKey('open-workflow-editor')),
          findsOneWidget,
        );
        expect(await loadDraft(key), isNull);
        expect(
          state.mcpOnSave,
          isNull,
          reason:
              'successful close occurs only after the callback and draft clear',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      });
    },
  );

  testWidgets(
    'failed async save keeps the editor, root metadata and existing draft',
    (tester) async {
      await tester.runAsync(() async {
        const documentId = 'document-failure-17';
        const key = 'document:document-failure-17';
        final graph = _graph(
          documentId: documentId,
          nodeId: 'unconnected-start',
          extraFields: {'owner_tag': 'must-survive-failure'},
        );
        final callbackStarted = Completer<void>();
        await openEditor(
          tester,
          graph: graph,
          documentId: documentId,
          onSave: (_) async {
            callbackStarted.complete();
            throw StateError('simulated commit failure');
          },
        );
        await saveDraft(key, graph);

        await tester.tap(find.byKey(const ValueKey('editor-desktop-save')));
        await tester.pump();
        await callbackStarted.future.timeout(const Duration(seconds: 5));
        await tester.pump();
        expect(find.byType(PipelineEditorPage), findsOneWidget);
        expect(await loadDraft(key), isNotNull);
        expect(
          state.currentGraph!.extraFields['owner_tag'],
          'must-survive-failure',
        );
        expect(state.mcpOnSave, isNotNull);
        expect(
          tester.takeException(),
          isNull,
          reason: 'the page reports the save error instead of leaking an async exception',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      });
    },
  );

  testWidgets(
    'template draft restores root extras by stable document id before saving',
    (tester) async {
      await tester.runAsync(() async {
        const documentId = 'stable-template-identifier';
        const key = 'document:stable-template-identifier';
        final initial = _graph(
          documentId: documentId,
          nodeId: 'initial-start',
          extraFields: {'initial_only': true},
        );
        final draft = _graph(
          documentId: documentId,
          nodeId: 'draft-start-only',
          extraFields: {
            'restored_metadata': {'origin': 'template-draft', 'rev': 11},
          },
        );
        await saveDraft(key, draft);
        PipelineGraph? saved;
        await openEditor(
          tester,
          graph: initial,
          documentId: documentId,
          onSave: (snapshot) async {
            saved = snapshot.deepCopy();
          },
        );

        await pumpUntil(
          tester,
          () => state.currentGraph?.extraFields['restored_metadata'] != null,
        );
        expect(state.currentGraph!.nodes.single.id, 'draft-start-only');
        expect(state.currentGraph!.extraFields['documentId'], documentId);
        expect(state.currentGraph!.extraFields['restored_metadata'], {
          'origin': 'template-draft',
          'rev': 11,
        });
        expect(GraphExecutor.validateDocument(state.currentGraph!), isEmpty);

        final pending = Future<void>.sync(() => state.mcpOnSave!());
        await pending;
        await tester.pump();
        expect(saved!.nodes.single.id, 'draft-start-only');
        expect(saved!.extraFields['restored_metadata'], {
          'origin': 'template-draft',
          'rev': 11,
        });
        expect(await loadDraft(key), isNull);
        expect(
          find.byType(PipelineEditorPage),
          findsOneWidget,
          reason:
              'MCP save persists but intentionally does not close the editor',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      });
    },
  );
}
