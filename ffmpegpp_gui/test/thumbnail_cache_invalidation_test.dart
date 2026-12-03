import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/container_detail_page.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/task_process_runner.dart';
import 'package:ffmpegpp_gui/services/thumbnail_service.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/task_card.dart';
import 'package:ffmpegpp_gui/widgets/video_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

final class _ControlledProcess implements Process {
  _ControlledProcess(this.output);
  final String output;
  final _exit = Completer<int>();
  final _out = StreamController<List<int>>();
  final _err = StreamController<List<int>>();

  void succeed(int marker) {
    File(output).writeAsBytesSync([marker]);
    _exit.complete(0);
    unawaited(_out.close());
    unawaited(_err.close());
  }

  @override
  int get pid => 1;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  Stream<List<int>> get stdout => _out.stream;
  @override
  Stream<List<int>> get stderr => _err.stream;
  @override
  IOSink get stdin => throw UnsupportedError('No stdin');
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}

class _MemoryConfig extends ConfigService {
  final _config = AppConfig()
    ..language = 'en'
    ..aiEnabled = false
    ..autosaveEnabled = false
    ..nodeMiniMap = false
    ..pillStyle = 'gray'
    ..glassEffect = 'gray'
    ..cardStyle = 'gray';
  @override
  AppConfig get config => _config;
  @override
  Future<void> flush() async {}
  @override
  void dispose() {}
}

class _ThumbnailState extends AppState {
  _ThumbnailState(this.file)
    : container = FileContainer(
        id: 'cache-container',
        name: 'Cache container',
        items: [ContainerItem(fileId: file.id, index: 1)],
      );
  final VideoFile file;
  final FileContainer container;
  final _memoryConfig = _MemoryConfig();
  @override
  ConfigService get configService => _memoryConfig;
  @override
  List<VideoFile> get videos => [file];
  @override
  List<FileContainer> get containers => [container];
  @override
  VideoFile? videoById(String id) => id == file.id ? file : null;
}

List<Image> _fileImages(WidgetTester tester) => [
  for (final image in tester.widgetList<Image>(
    find.byType(Image, skipOffstage: false),
  ))
    if (switch (image.image) {
      FileImage() => true,
      ResizeImage(imageProvider: FileImage()) => true,
      _ => false,
    }) image,
];

bool _fileImagesDecoded(WidgetTester tester) {
  final images = _fileImages(tester);
  return images.isNotEmpty && images.every((image) {
    final raw = tester.widgetList<RawImage>(find.descendant(
      of: find.byWidget(image, skipOffstage: false),
      matching: find.byType(RawImage, skipOffstage: false),
    ));
    return raw.isNotEmpty && raw.every((widget) => widget.image != null);
  });
}

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!condition() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
    }
  });
  await tester.pumpAndSettle();
  expect(condition(), isTrue);
  expect(tester.takeException(), isNull);
}

void main() {
  test('new epoch waits for and discards an old in-flight result', () async {
    final cache = await Directory.systemTemp.createTemp('cache_epoch_');
    addTearDown(() => cache.delete(recursive: true));
    final starts = List.generate(2, (_) => Completer<_ControlledProcess>());
    var launched = 0;
    final service = ThumbnailService.forTesting(
      cacheDirectory: cache,
      runner: TaskProcessRunner(starter: (_, args) async {
        final process = _ControlledProcess(args.last);
        starts[launched++].complete(process);
        return process;
      }),
    );
    final old = service.requestThumbnail('source.mp4');
    final first = await starts.first.future.timeout(const Duration(seconds: 5));
    ThumbnailService.notifyCacheCleared();
    final fresh = service.requestThumbnail('source.mp4');
    expect(launched, 1);
    first.succeed(1);
    expect(await old, isNull);
    final second = await starts.last.future.timeout(const Duration(seconds: 5));
    second.succeed(2);
    final path = await fresh;
    expect(path, isNotNull);
    expect(await File(path!).readAsBytes(), [2]);
    expect(launched, 2);
  });

  test('invalidation drops queued generation without launching it', () async {
    final cache = await Directory.systemTemp.createTemp('cache_queue_epoch_');
    addTearDown(() => cache.delete(recursive: true));
    final started = Completer<_ControlledProcess>();
    var launches = 0;
    final service = ThumbnailService.forTesting(
      cacheDirectory: cache,
      maxConcurrent: 1,
      runner: TaskProcessRunner(starter: (_, args) async {
        launches++;
        final process = _ControlledProcess(args.last);
        started.complete(process);
        return process;
      }),
    );
    final first = service.requestThumbnail('first.mp4');
    final process = await started.future.timeout(const Duration(seconds: 5));
    final queued = service.requestThumbnail('queued.mp4');
    ThumbnailService.notifyCacheCleared();
    process.succeed(1);
    expect(await first, isNull);
    expect(await queued, isNull);
    expect(launches, 1);
  });

  for (final kind in ['video', 'task', 'container', 'editor']) {
    testWidgets('$kind refreshes cleared thumbnails only while visible', (tester) async {
      final (directory, calls, fakeFfmpeg, file, cache) =
          (await tester.runAsync(() async {
            // Real file I/O and child processes cannot complete in FakeAsync.
            final directory = await Directory.systemTemp.createTemp('mounted_cache_');
            final calls = File('${directory.path}/calls');
            final fakeFfmpeg = File('${directory.path}/ffmpeg');
            final icon = File('rele/icon.png').absolute.path;
            await fakeFfmpeg.writeAsString(
              '#!/bin/sh\n'
              'for output do :; done\n'
              'printf x >> "${calls.path}"\n'
              'cp "$icon" "\$output"\n',
            );
            final chmod = await Process.run('chmod', ['+x', fakeFfmpeg.path]);
            expect(chmod.exitCode, 0);
            final source = File('${directory.path}/source.mp4');
            await source.writeAsBytes([0]);
            final file = VideoFile(
              id: 'cache-source', filename: 'source.mp4', filepath: source.path, parsed: true,
            );
            final cache = File(
              '${Directory.systemTemp.path}/ffmpegpp_thumb_'
              '${ThumbnailService.stableHash(file.filepath)}.jpg',
            );
            await File(icon).copy(cache.path);
            return (directory, calls, fakeFfmpeg, file, cache);
          }))!;
      final state = _ThumbnailState(file);
      state.config.ffmpegPath = fakeFfmpeg.path;
      final active = ValueNotifier(true);
      final oldMobile = debugIsMobilePlatformOverride;
      debugIsMobilePlatformOverride = true;
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      const windowChannel = MethodChannel('window_manager');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(windowChannel, (_) async => false);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 500));
        state.dispose();
        active.dispose();
        tester.view.reset();
        debugIsMobilePlatformOverride = oldMobile;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(windowChannel, null);
        await tester.runAsync(() async {
          if (await cache.exists()) await cache.delete();
          await directory.delete(recursive: true);
        });
      });
      final Widget child = switch (kind) {
        'video' => Scaffold(body: VideoCard(video: file)),
        'task' => Scaffold(body: TaskCard(
          task: TaskInfo(
            id: 'cache-task', videoId: file.id, filename: file.filename,
            inputPath: file.filepath, outputPath: '${directory.path}/out.mp4',
            config: TranscodeConfig(),
          ),
          detailsInSheet: true,
        )),
        'container' => ContainerDetailPage(containerId: state.container.id),
        _ => PipelineEditorPage(
          video: file,
          initialGraph: PipelineGraph(nodes: [
            PipelineNode(id: 'cache-start', type: PipelineStepType.start, x: 3000, y: 3000),
          ]),
          onSave: (_) {},
        ),
      };
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.dark(glassEffect: 'gray'),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: ValueListenableBuilder<bool>(
            valueListenable: active,
            child: child,
            builder: (_, visible, child) => TickerMode(
              enabled: visible,
              child: Offstage(offstage: !visible, child: child),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      if (kind == 'editor') {
        final node = find.byWidgetPredicate((widget) {
          final key = widget.key;
          return key is ValueKey<String> && key.value.startsWith('node-');
        }).hitTestable();
        await tester.tap(node.first);
        await tester.pumpAndSettle();
      }
      await _waitFor(tester, () => _fileImagesDecoded(tester));
      final oldImageKey = _fileImages(tester).single.key;
      active.value = false;
      await tester.pumpAndSettle();
      await tester.runAsync(() => cache.delete());
      PaintingBinding.instance.imageCache..clear()..clearLiveImages();
      ThumbnailService.notifyCacheCleared();
      await tester.pumpAndSettle();
      expect(_fileImages(tester), isEmpty);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      expect(calls.existsSync(), isFalse);
      expect(cache.existsSync(), isFalse);
      await tester.runAsync(() async {
        active.value = true;
        await tester.pump();
      });
      await _waitFor(tester, () => calls.existsSync() && _fileImagesDecoded(tester));
      expect(calls.readAsStringSync(), 'x');
      expect(cache.existsSync(), isTrue);
      expect(_fileImages(tester).single.key, isNot(oldImageKey));
      await tester.runAsync(() async {
        await cache.delete();
        PaintingBinding.instance.imageCache..clear()..clearLiveImages();
        ThumbnailService.notifyCacheCleared();
        await tester.pump();
      });
      await _waitFor(tester, () => calls.readAsStringSync() == 'xx' && _fileImagesDecoded(tester));
      await tester.pumpWidget(const SizedBox.shrink());
      ThumbnailService.notifyCacheCleared();
      await tester.pump();
      expect(tester.takeException(), isNull);
    }, skip: !Platform.isLinux && !Platform.isMacOS);
  }
}
