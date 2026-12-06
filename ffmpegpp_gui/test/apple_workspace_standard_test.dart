import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/config_library_page.dart';
import 'package:ffmpegpp_gui/pages/container_detail_page.dart';
import 'package:ffmpegpp_gui/pages/project_page.dart';
import 'package:ffmpegpp_gui/pages/quick_config_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/quick_config_pipeline.dart';
import 'package:ffmpegpp_gui/services/quick_config_storage.dart';
import 'package:ffmpegpp_gui/theme/app_design_tokens.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:ffmpegpp_gui/widgets/container_card.dart';
import 'package:ffmpegpp_gui/widgets/video_card.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _MemoryConfig extends ConfigService {
  final settings = AppConfig()
    ..language = 'en'
    ..editMode = 0
    ..cardStyle = 'liquid'
    ..menuStyle = 'gray'
    ..pillStyle = 'gray'
    ..disableAnimations = true
    ..autosaveEnabled = false;
  List<Map<String, dynamic>> entries = [];

  @override
  AppConfig get config => settings;
  @override
  Future<List<Map<String, dynamic>>> loadLibrary() async => entries;
  @override
  Future<void> saveTaskHistory(List<Map<String, dynamic>> tasks) async {}
  @override
  void dispose() {}
}

class _WorkspaceState extends AppState {
  final storage = _MemoryConfig();
  final files = <VideoFile>[];
  final groups = <FileContainer>[];
  int? appliedIndex;

  @override
  ConfigService get configService => storage;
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
  void updateContainerItemIndex(String containerId, String fileId, int index) {
    appliedIndex = index;
    notifyListeners();
  }
}

class _EmptyQuickDirectory implements Directory {
  @override
  Future<Directory> create({bool recursive = false}) async => this;
  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => const Stream<FileSystemEntity>.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

VideoFile _file(String id, {bool parsed = false}) => VideoFile(
  id: id,
  filename: '$id — a descriptive media filename for this project.mp4',
  filepath: '/nonexistent/ffmpegpp-workspace-$id.mp4',
  parsed: parsed,
  width: 3840,
  height: 2160,
  codec: 'H.264',
  sizeMb: 128.5,
);

Future<void> _mount(
  WidgetTester tester,
  _WorkspaceState state,
  Widget home, {
  bool mobile = true,
  Brightness brightness = Brightness.light,
  double textScale = 2,
}) async {
  final previousMobile = debugIsMobilePlatformOverride;
  debugIsMobilePlatformOverride = mobile;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 760);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
    debugIsMobilePlatformOverride = previousMobile;
    tester.view.reset();
  });
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: brightness == Brightness.light
            ? AppTheme.light()
            : AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: true,
          ),
          // Media preview loaders respect inactive tickers, keeping tests IO-free.
          child: TickerMode(enabled: false, child: child!),
        ),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

// Icons may use FittedBox internally. The regression is text being scaled down,
// so inspect only Text ancestors and verify the actual paragraph still uses 2x.
void _expectUnscaledText(WidgetTester tester, Finder texts) {
  expect(texts, findsWidgets);
  expect(
    find.ancestor(of: texts, matching: find.byType(FittedBox)),
    findsNothing,
  );
  final paragraphs = find.descendant(
    of: texts,
    matching: find.byType(RichText),
  );
  expect(paragraphs, findsWidgets);
  for (final element in paragraphs.evaluate()) {
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byElementPredicate((candidate) => identical(candidate, element)),
    );
    expect(paragraph.textScaler.scale(14), 28);
  }
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      '$brightness media cards retain readable text and 44pt actions at 2x',
      (tester) async {
        final state = _WorkspaceState();
        final file = _file('clip', parsed: true);
        final group = FileContainer(
          id: 'group',
          name: 'Media collection with a descriptive title',
          items: [ContainerItem(fileId: file.id, index: 1)],
        );
        state.files.add(file);
        state.groups.add(group);
        await _mount(
          tester,
          state,
          Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  VideoCard(video: file),
                  ContainerCard(container: group),
                ],
              ),
            ),
          ),
          brightness: brightness,
        );
        expect(find.byType(AppCard), findsNWidgets(2));
        expect(find.byType(BackdropFilter), findsNothing);
        _expectUnscaledText(
          tester,
          find.descendant(
            of: find.byType(AppCard),
            matching: find.byType(Text),
          ),
        );
        for (final button in find.byType(IconButton).evaluate()) {
          final size = tester.getSize(find.byWidget(button.widget));
          expect(
            size.width,
            greaterThanOrEqualTo(AppDesignTokens.minimumTouchTarget),
          );
          expect(
            size.height,
            greaterThanOrEqualTo(AppDesignTokens.minimumTouchTarget),
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'container order has an explicit 44pt edit action and numeric submission',
    (tester) async {
      final state = _WorkspaceState();
      final first = _file('first');
      final second = _file('second');
      state.files.addAll([first, second]);
      state.groups.add(
        FileContainer(
          id: 'group',
          name: 'A project collection',
          items: [
            ContainerItem(fileId: first.id, index: 1),
            ContainerItem(fileId: second.id, index: 2),
          ],
        ),
      );
      await _mount(
        tester,
        state,
        const ContainerDetailPage(containerId: 'group'),
      );
      final control = find.byKey(const ValueKey('container_index_first'));
      expect(tester.getSize(control).shortestSide, greaterThanOrEqualTo(44));
      await _tapKey(tester, 'container_index_first');
      final editor = find.byKey(const ValueKey('container_index_editor_first'));
      expect(
        tester.widget<TextField>(editor).keyboardType,
        TextInputType.number,
      );
      await tester.enterText(editor, '2');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(state.appliedIndex, 2);
      expect(editor, findsNothing);
      _expectUnscaledText(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('container_index_first')),
          matching: find.byType(Text),
        ),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'project no-results state can clear search without losing media',
    (tester) async {
      final state = _WorkspaceState()..files.add(_file('alpha'));
      await _mount(tester, state, const ProjectPage());
      await _tapKey(tester, 'project_search');
      await tester.enterText(find.byType(TextField), 'no matching file');
      await tester.pumpAndSettle();
      expect(find.byType(VideoCard), findsNothing);
      await _tapKey(tester, 'project_clear_search');
      expect(find.byType(VideoCard), findsOneWidget);
      expect(state.files, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mobile project selection supports Shift+Space and selected semantics',
    (tester) async {
      final state = _WorkspaceState()..files.add(_file('alpha'));
      await _mount(tester, state, const ProjectPage());
      final card = find.byType(VideoCard);
      final row = find.ancestor(of: card, matching: find.byType(InkWell)).first;
      final content = find
          .descendant(of: row, matching: find.byType(AnimatedContainer))
          .first;
      Focus.of(tester.element(content)).requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('project_exit_selection')),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'library metadata wraps instead of shrinking and overflow remains reachable',
    (tester) async {
      final previousDirectory = QuickConfigStorage.directoryOverride;
      QuickConfigStorage.directoryOverride = _EmptyQuickDirectory();
      addTearDown(
        () => QuickConfigStorage.directoryOverride = previousDirectory,
      );
      final state = _WorkspaceState();
      state.storage.entries = [
        {
          'id': 'preset',
          'name': 'A descriptive saved configuration name',
          'description':
              'Keep the original details visible at large text sizes.',
          'format': 'v3',
          'graph': PipelineGraph().toJson(),
          'updated_at': '2026-01-01T00:00:00Z',
        },
      ];
      await _mount(tester, state, const ConfigLibraryPage(), mobile: false);
      final card = find.byType(AppCard);
      expect(card, findsOneWidget);
      _expectUnscaledText(
        tester,
        find.descendant(of: card, matching: find.byType(Text)),
      );
      expect(find.text('0 nodes'), findsOneWidget);
      expect(find.text('0 links'), findsOneWidget);
      final more = find.descendant(of: card, matching: find.byTooltip('More'));
      expect(tester.getSize(more).shortestSide, greaterThanOrEqualTo(44));
      expect(state.storage.entries.single['id'], 'preset');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'quick editor groups are opaque and Save & queue retains callback order',
    (tester) async {
      final state = _WorkspaceState();
      final events = <String>[];
      final node = createQuickConfigNode(
        PipelineStepType.audioVolume,
        MediaType.audio,
      );
      await _mount(
        tester,
        state,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<QuickConfig>(
                context: context,
                animationStyle: AnimationStyle.noAnimation,
                builder: (_) => QuickConfigPage(
                  config: QuickConfig(
                    id: 'quick',
                    name: 'Audio preset',
                    fileType: QuickFileType.audio,
                    nodes: [node],
                  ),
                  isZh: false,
                  onSave: (_) async => events.add('save'),
                  onExecute: (_, _) async => events.add('queue'),
                ),
              ),
              child: const Text('Open quick editor'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open quick editor'));
      await tester.pumpAndSettle();
      final group = find
          .ancestor(
            of: find.byKey(const ValueKey('quick_catalog')),
            matching: find.byType(Container),
          )
          .first;
      final decoration =
          tester.widget<Container>(group).decoration! as BoxDecoration;
      expect(decoration.color!.a, 1);
      final remove = find.byKey(ValueKey('quick_remove_${node.id}'));
      expect(tester.getSize(remove).shortestSide, greaterThanOrEqualTo(44));
      await _tapKey(tester, 'quick_execute');
      expect(events, ['save', 'queue']);
      expect(find.byType(QuickConfigPage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
