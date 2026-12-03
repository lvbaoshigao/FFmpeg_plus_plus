import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/container_detail_page.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/pages/project_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/container_card.dart';
import 'package:ffmpegpp_gui/widgets/video_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _MemoryConfig extends ConfigService {
  final _value = AppConfig()
    ..language = 'en'
    ..editMode = 1
    ..aiEnabled = false
    ..autosaveEnabled = false
    ..cardStyle = 'gray'
    ..pillStyle = 'gray'
    ..menuStyle = 'gray'
    ..glassEffect = 'gray';

  @override
  AppConfig get config => _value;
  @override
  Future<void> update(AppConfig Function(AppConfig) transform) async {
    transform(_value);
  }

  @override
  Future<void> flush() async {}
  @override
  void dispose() {}
}

class _TargetState extends AppState {
  _TargetState() {
    final graph = PipelineGraph(
      nodes: [
        PipelineNode(id: 'start', type: PipelineStepType.start),
        PipelineNode(id: 'unlinked', type: PipelineStepType.mediaConvert),
        PipelineNode(id: 'output', type: PipelineStepType.output),
      ],
    );
    files.add(
      VideoFile(
        id: 'target-file',
        filename: 'target.png',
        filepath: File('rele/icon.png').absolute.path,
        parsed: true,
        fileMediaType: MediaType.image,
        pipelineGraph: graph,
      ),
    );
    groups.add(
      FileContainer(
        id: 'target-container',
        name: 'Target container',
        items: [ContainerItem(fileId: files.single.id, index: 0)],
        pipelineGraph: graph.deepCopy(),
      ),
    );
  }

  final _memory = _MemoryConfig();
  final files = <VideoFile>[];
  final groups = <FileContainer>[];
  int graphWrites = 0;
  int configWrites = 0;

  @override
  ConfigService get configService => _memory;
  @override
  List<VideoFile> get videos => files;
  @override
  List<VideoFile> get standaloneVideos => files;
  @override
  List<FileContainer> get containers => groups;
  @override
  VideoFile? videoById(String id) =>
      files.where((file) => file.id == id).firstOrNull;

  @override
  void updateVideoConfig(String id, TranscodeConfig config) {
    configWrites++;
  }

  @override
  void updateVideoPipeline(String id, PipelineGraph graph) {
    final index = files.indexWhere((file) => file.id == id);
    if (index < 0) return; // Preserve the generic updater's tolerant contract.
    files[index] = files[index].copyWith(pipelineGraph: graph);
    graphWrites++;
  }

  @override
  void updateContainerPipeline(String id, PipelineGraph graph) {
    final index = groups.indexWhere((container) => container.id == id);
    if (index < 0) return;
    groups[index].pipelineGraph = graph;
    graphWrites++;
  }
}

// Capture the real parent's callback when it opens the editor. The callback is
// the boundary under test; canvas rendering and draft error handling have their
// own editor regressions and need not be mounted again for every entry point.
class _EditorRouteObserver extends NavigatorObserver {
  PipelineEditorPage? opened;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is MaterialPageRoute<dynamic>) {
      final page = route.builder(navigator!.context);
      if (page is PipelineEditorPage) opened = page;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const windowChannel = MethodChannel('window_manager');
  bool? previousMobile;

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

  for (final entry in [
    'project',
    'video card',
    'container card',
    'container detail',
  ]) {
    testWidgets(
      '$entry save rejects a target removed after opening the editor',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final state = _TargetState();
        final observer = _EditorRouteObserver();
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          state.dispose();
        });
        final Widget home = switch (entry) {
          'project' => const ProjectPage(),
          'video card' => Scaffold(body: VideoCard(video: state.files.single)),
          'container card' => Scaffold(
            body: ContainerCard(container: state.groups.single),
          ),
          _ => ContainerDetailPage(containerId: state.groups.single.id),
        };
        await tester.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: state,
            child: MaterialApp(
              theme: AppTheme.dark(glassEffect: 'gray'),
              navigatorObservers: [observer],
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: home,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final edit = entry == 'project' || entry == 'video card'
            ? find.descendant(
                of: find.byType(VideoCard).first,
                matching: find.byTooltip('Edit'),
              )
            : find
                  .byTooltip(
                    entry == 'container detail' ? 'Edit Pipeline' : 'Edit',
                  )
                  .first;
        await tester.tap(edit);
        if (entry == 'project') {
          await tester.pumpAndSettle();
          await tester.tap(
            find.widgetWithText(FilledButton, 'Open node editor'),
          );
        }
        await Future<void>.value();
        final editor = observer.opened;
        expect(editor, isNotNull);
        // Unmount navigation before a frame builds the canvas; retain its actual
        // onSave callback and the independent state the parent captured.
        await tester.pumpWidget(const SizedBox.shrink());
        final graph = PipelineGraph(
          nodes: [PipelineNode(id: 'saved', type: PipelineStepType.start)],
        );
        await Future<void>.sync(() => editor!.onSave(graph));
        expect(state.graphWrites, 1);
        final configWrites = state.configWrites;

        if (entry.startsWith('container')) {
          state.groups.clear();
        } else {
          state.files.clear();
        }
        await expectLater(
          Future<void>.sync(() => editor!.onSave(graph.deepCopy())),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('removed'),
            ),
          ),
        );
        expect(
          state.graphWrites,
          1,
          reason: 'A deleted target must not report a successful no-op update',
        );
        expect(
          state.configWrites,
          configWrites,
          reason: 'Failure must precede other parent save side effects',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
