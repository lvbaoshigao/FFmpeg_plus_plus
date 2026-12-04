import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/pages/quick_config_page.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/ai_chat_history.dart';
import 'package:ffmpegpp_gui/theme/app_strings.dart';
import 'package:ffmpegpp_gui/widgets/option_menu_bar.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/clip_step_editor.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/frame_step_editor.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/image_crop_step_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Future<void> _pumpEditor(WidgetTester tester, Widget editor) =>
    tester.pumpWidget(
      ChangeNotifierProvider<AppState>(
        create: (_) => AppState(),
        child: MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: editor)),
        ),
      ),
    );

class _DelayedImage implements File {
  final ready = Completer<bool>();
  int reads = 0;
  @override
  String get path => '/virtual/old.png';
  @override
  Future<bool> exists() => ready.future;
  @override
  Future<Uint8List> readAsBytes() async {
    reads++;
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aXioAAAAASUVORK5CYII=',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _ImageOverrides extends IOOverrides {
  _ImageOverrides(this.image);
  final _DelayedImage image;
  @override
  File createFile(String path) =>
      path == image.path ? image : super.createFile(path);
}

Future<AiPanelApi> _pumpAi(WidgetTester tester, AppState state) async {
  tester.view.physicalSize = const Size(1200, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AiPanelApi? api;
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        home: Scaffold(
          body: AiPanelView(
            strings: AppStrings.en,
            existingNodes: const [],
            existingConnections: const [],
            startExpanded: true,
            hideHeader: false,
            onApiReady: (value) => api = value,
            onApplyGraph: (_, _) {},
            onMergeGraph: (_, _) {},
            onModifyNodeParams: (_, _) => true,
            onClearAll: () {},
            onUndo: () {},
            onRedo: () {},
            onSave: () {},
            onAddNode: (_, _, _) => 'node',
            onAddGate: (_, _, _) => 'gate',
            onSetGateParams: (_, _) => true,
            onDeleteNode: (_) {},
            onConnectNodes: (_, _) => true,
            onDisconnectNodes: (_) => true,
            onCancelTasks: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return api!;
}

Future<void> _until(WidgetTester tester, bool Function() done) async {
  final watch = Stopwatch()..start();
  while (!done() && watch.elapsed < const Duration(seconds: 5)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
  expect(tester.takeException(), isNull);
}

// Keep the completed global queue tail in the real zone between widget tests.
// Starting it there and pumping both zones avoids retaining a dead FakeAsync.
Future<void> _drainHistory(WidgetTester tester) async {
  var drained = false;
  await tester.runAsync(() async {
    unawaited(
      AiChatHistory.saveSession(
        title: 'Drain',
        provider: 'test',
        model: 'test',
        messages: const [],
      ).then((_) => drained = true),
    );
  });
  await _until(tester, () => drained);
}

ScaleMenuButton<VoidCallback> _menu(WidgetTester tester, String tooltip) =>
    tester.widget<ScaleMenuButton<VoidCallback>>(
      find.byWidgetPredicate(
        (widget) =>
            widget is ScaleMenuButton<VoidCallback> &&
            widget.tooltip == tooltip,
      ),
    );

final class _HistoryMemory extends IOOverrides {
  final firstWrite = Completer<void>();
  final release = Completer<void>();
  final files = <String, String>{};
  var writes = 0;
  @override
  Directory createDirectory(String path) => path.endsWith('ai_history')
      ? _MemoryDirectory(path, this)
      : super.createDirectory(path);
  @override
  File createFile(String path) => path.contains('session_')
      ? _MemoryFile(path, this)
      : super.createFile(path);
}

class _MemoryDirectory implements Directory {
  _MemoryDirectory(this.path, this.memory);
  @override
  final String path;
  final _HistoryMemory memory;
  @override
  Future<bool> exists() async => true;
  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => Stream.fromIterable(
    memory.files.keys.map((path) => _MemoryFile(path, memory)),
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemoryFile implements File {
  _MemoryFile(this.path, this.memory);
  @override
  final String path;
  final _HistoryMemory memory;
  @override
  Future<bool> exists() async => memory.files.containsKey(path);
  @override
  Stream<List<int>> openRead([int? start, int? end]) =>
      Stream.value(utf8.encode(memory.files[path]!));
  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    memory.writes++;
    if (memory.writes == 1) {
      memory.firstWrite.complete();
      await memory.release.future;
    }
    memory.files[path] = contents;
    return this;
  }

  @override
  Future<File> rename(String newPath) async {
    memory.files[newPath] = memory.files.remove(path)!;
    return _MemoryFile(newPath, memory);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory historyRoot;
  final previousHistoryDirectory = AiChatHistory.directoryOverride;
  setUpAll(() async {
    historyRoot = await Directory.systemTemp.createTemp('audit_chat_history_');
    AiChatHistory.directoryOverride = Directory(
      '${historyRoot.path}/ai_history',
    );
  });
  tearDownAll(() async {
    AiChatHistory.directoryOverride = previousHistoryDirectory;
    await historyRoot.delete(recursive: true);
  });
  testWidgets('repeated wizard close leaves the underlying route intact', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => Scaffold(
                      body: TextButton(
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => QuickConfigPage(
                            config: QuickConfig(
                              id: 'close',
                              fileType: QuickFileType.audio,
                              nodes: [],
                            ),
                            isZh: false,
                            onSave: (_) async {},
                          ),
                        ),
                        child: const Text('Open wizard'),
                      ),
                    ),
                  ),
                ),
                child: const Text('Root'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Root'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open wizard'));
    await tester.pumpAndSettle();
    final close = tester
        .widget<IconButton>(find.byKey(const ValueKey('quick_close')))
        .onPressed!;
    close();
    close();
    await tester.pumpAndSettle();
    expect(find.byType(QuickConfigPage), findsNothing);
    expect(find.text('Open wizard'), findsOneWidget);
    expect(find.text('Root'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('repeated dirty wizard close shows one discard confirmation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => QuickConfigPage(
                    config: QuickConfig(
                      id: 'dirty-close',
                      fileType: QuickFileType.audio,
                      nodes: [],
                    ),
                    isZh: false,
                    onSave: (_) async {},
                  ),
                ),
                child: const Text('Open wizard'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open wizard'));
    await tester.pumpAndSettle();
    final add = find.byKey(const ValueKey('quick_pick_audioVolume'));
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    final close = tester
        .widget<IconButton>(find.byKey(const ValueKey('quick_close')))
        .onPressed!;
    close();
    close();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.byType(QuickConfigPage), findsOneWidget);
    close();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(QuickConfigPage), findsNothing);
    expect(find.text('Open wizard'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'external clip edits refresh fields and supersede pending preview',
    (tester) async {
      final pending = <Completer<String?>>[];
      final times = <double>[];
      Map<String, dynamic> params = {'start_time': 1.0, 'end_time': 8.0};
      Widget editor() => ClipStepEditor(
        key: const ValueKey('clip'),
        params: params,
        onChanged: () {},
        videoPath: 'source.mp4',
        videoDuration: 10,
        isZh: false,
        generatePreview: (_, time, {width = 480}) {
          times.add(time);
          final result = Completer<String?>();
          pending.add(result);
          return result.future;
        },
      );
      await _pumpEditor(tester, editor());
      params['start_time'] = 4.0;
      await _pumpEditor(tester, editor());
      expect(
        tester
            .widgetList<TextFormField>(find.byType(TextFormField))
            .first
            .controller!
            .text,
        '00:00:04.000',
      );
      expect(times, [1.0, 4.0]);
      pending.first.complete('/obsolete.png');
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      pending.last.complete(null);
      await tester.pumpAndSettle();
      params = {'start_time': 2.0, 'end_time': 7.0};
      await _pumpEditor(tester, editor());
      expect(
        tester
            .widgetList<TextFormField>(find.byType(TextFormField))
            .last
            .controller!
            .text,
        '00:00:07.000',
      );
      pending.last.complete(null);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'external frame edits refresh time and supersede pending preview',
    (tester) async {
      final pending = <Completer<String?>>[];
      final times = <double>[];
      final params = <String, dynamic>{'time': 1.0};
      Widget editor() => FrameStepEditor(
        key: const ValueKey('frame'),
        params: params,
        onChanged: () {},
        videoPath: 'source.mp4',
        videoDuration: 10,
        isZh: false,
        generatePreview: (_, time, {width = 640}) {
          times.add(time);
          final result = Completer<String?>();
          pending.add(result);
          return result.future;
        },
      );
      await _pumpEditor(tester, editor());
      params['time'] = 5.0;
      await _pumpEditor(tester, editor());
      expect(times, [1.0, 5.0]);
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).first)
            .controller!
            .text,
        '00:00:05.000',
      );
      pending.first.complete('/obsolete.png');
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      pending.last.complete(null);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('late image read cannot initialize a disconnected source', (
    tester,
  ) async {
    final image = _DelayedImage();
    await IOOverrides.runWithIOOverrides(() async {
      final params = <String, dynamic>{};
      Widget editor(String? path) => ImageCropStepEditor(
        key: const ValueKey('image'),
        params: params,
        onChanged: () {},
        sourceImagePath: path,
        isZh: false,
      );
      await _pumpEditor(tester, editor(image.path));
      await _pumpEditor(tester, editor(null));
      image.ready.complete(true);
      await tester.pumpAndSettle();
      expect(image.reads, 0);
      expect(params['crop_w'], 0);
      expect(find.textContaining('Original:'), findsNothing);
      expect(tester.takeException(), isNull);
    }, _ImageOverrides(image));
  });

  testWidgets(
    'image crop fields follow an undo snapshot and later in-place edits',
    (tester) async {
      var params = <String, dynamic>{
        'crop_x': 1,
        'crop_y': 2,
        'crop_w': 10,
        'crop_h': 20,
      };
      Widget editor() => ImageCropStepEditor(
        key: const ValueKey('image'),
        params: params,
        onChanged: () {},
        isZh: false,
      );
      List<String> values() => tester
          .widgetList<TextField>(find.byType(TextField))
          .map((field) => field.controller!.text)
          .toList();
      await _pumpEditor(tester, editor());
      params = {'crop_x': 5, 'crop_y': 6, 'crop_w': 30, 'crop_h': 40};
      await _pumpEditor(tester, editor());
      expect(values(), ['5', '6', '30', '40']);
      params['crop_w'] = 50;
      await _pumpEditor(tester, editor());
      expect(values(), ['5', '6', '50', '40']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'late chat save cannot bind the next chat and its pending save is retained',
    (tester) async {
      final state = AppState()..config.language = 'en';
      addTearDown(state.dispose);
      final memory = _HistoryMemory();
      addTearDown(() {
        if (!memory.release.isCompleted) memory.release.complete();
      });
      await IOOverrides.runWithIOOverrides(() async {
        final api = await _pumpAi(tester, state);
        api.importMessages([
          {'role': 'user', 'content': 'Conversation A'},
        ]);
        await tester.tap(find.byTooltip('History'));
        await tester.pumpAndSettle();
        void save() {
          final menu = _menu(tester, 'History actions');
          menu.onSelected(menu.items.first.value);
        }

        save();
        await tester.pumpAndSettle();
        expect(memory.firstWrite.isCompleted, isTrue);
        api.importMessages([
          {'role': 'user', 'content': 'Conversation B'},
        ]);
        save();
        memory.release.complete();
        await tester.pumpAndSettle();
        expect(memory.writes, 2);
        final saved = memory.files.values
            .map((value) => jsonDecode(value) as Map)
            .toList();
        expect(saved, hasLength(2));
        expect(
          saved.map((entry) => entry['title']),
          unorderedEquals(['Conversation A', 'Conversation B']),
        );
        save();
        await tester.pumpAndSettle();
        expect(memory.files, hasLength(2));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 600));
        await _drainHistory(tester);
      }, memory);
    },
  );

  for (final multi in [false, true]) {
    testWidgets('AI request honors multi-key mode $multi', (tester) async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      late HttpServer server;
      final headers = <String?>[];
      await tester.runAsync(() async {
        server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        ).timeout(const Duration(seconds: 3));
        // Socket listeners must also belong to the real async zone.
        server.listen((request) async {
          try {
            await request.drain<void>();
            headers.add(request.headers.value(HttpHeaders.authorizationHeader));
            request.response.headers.contentType = ContentType(
              'text',
              'event-stream',
            );
            request.response.write(
              'data: {"choices":[{"delta":{"content":"Done"},"finish_reason":"stop"}]}\n\n',
            );
            request.response.write('data: [DONE]\n\n');
            await request.response.close();
          } on Object {
            // Unmounting can close a client during fixture teardown.
          }
        });
      });
      final state = AppState();
      state.config
        ..language = 'en'
        ..aiEnabled = true
        ..aiAutoTitle = false
        ..activeAiProfileId = 'keys'
        ..aiProfiles = [
          AiProfile(
            id: 'keys',
            name: 'Keys',
            apiKey: 'single-key',
            apiKeys: ['multi-one', 'multi-two'],
            multiKeyEnabled: multi,
            apiUrl: 'http://127.0.0.1:${server.port}/v1/chat/completions',
            model: 'test-model',
            models: [AiModelEntry(id: 'test-model')],
          ),
        ];
      try {
        await _pumpAi(tester, state);
        for (var round = 0; round < 2; round++) {
          await tester.enterText(
            find.byKey(const ValueKey('ai-chat-input')),
            'Hello $round',
          );
          await tester.pump();
          final send = find
              .descendant(
                of: find.byTooltip('Send message'),
                matching: find.byWidgetPredicate(
                  (widget) => widget is FilledButton,
                ),
              )
              .first;
          tester.widget<FilledButton>(send).onPressed!();
          await tester.pump();
          await _until(
            tester,
            () =>
                headers.length == round + 1 &&
                find.byTooltip('Send message').evaluate().isNotEmpty,
          );
        }
        expect(
          headers,
          multi
              ? ['Bearer multi-one', 'Bearer multi-two']
              : ['Bearer single-key', 'Bearer single-key'],
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 600));
        try {
          await tester.runAsync(
            () => server.close(force: true).timeout(const Duration(seconds: 3)),
          );
          await _drainHistory(tester);
        } finally {
          state.dispose();
          HttpOverrides.global = previous;
        }
      }
    });
  }
}
