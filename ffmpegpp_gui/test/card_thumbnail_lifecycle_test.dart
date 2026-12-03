import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/thumbnail_service.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/task_card.dart';
import 'package:ffmpegpp_gui/widgets/video_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _MemoryConfig extends ConfigService {
  final _config = AppConfig()
    ..language = 'en'
    ..glassEffect = 'gray'
    ..cardStyle = 'gray';

  @override
  AppConfig get config => _config;

  @override
  Future<void> flush() async {}

  @override
  void dispose() {}
}

class _CardState extends AppState {
  final _memoryConfig = _MemoryConfig();

  @override
  ConfigService get configService => _memoryConfig;
}

List<String> _visibleThumbnails(WidgetTester tester) => [
  for (final image in tester.widgetList<Image>(find.byType(Image)))
    switch (image.image) {
      final ResizeImage resized =>
        (resized.imageProvider as FileImage).file.path,
      final FileImage file => file.file.path,
      _ => throw StateError('Expected a file thumbnail'),
    },
];

Future<void> _expectThumbnail(WidgetTester tester, String expected) async {
  await tester.runAsync(() async {
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
      if (_visibleThumbnails(tester).singleOrNull == expected) break;
    }
  });
  await tester.pumpAndSettle();
  expect(_visibleThumbnails(tester), [expected]);
  expect(tester.takeException(), isNull);
}

void main() {
  late Directory sourceDirectory;
  late _CardState state;
  late List<VideoFile> files;
  late List<File> cacheFiles;
  late File photo;

  setUp(() async {
    state = _CardState();
    sourceDirectory = await Directory.systemTemp.createTemp('card_thumbnails_');
    files = [
      for (final name in ['first.mp4', 'second.mp4'])
        VideoFile(
          id: 'same-slot',
          filename: name,
          filepath: '${sourceDirectory.path}/$name',
          parsed: true,
        ),
    ];
    cacheFiles = [
      for (final file in files)
        File(
          '${Directory.systemTemp.path}/ffmpegpp_thumb_'
          '${ThumbnailService.stableHash(file.filepath)}.jpg',
        ),
    ];
    for (final cache in cacheFiles) {
      await File('rele/icon.png').copy(cache.path);
    }
    photo = await File(
      'rele/icon.png',
    ).copy('${sourceDirectory.path}/photo.png');
  });

  tearDown(() async {
    state.dispose();
    for (final cache in cacheFiles) {
      if (await cache.exists()) await cache.delete();
    }
    await sourceDirectory.delete(recursive: true);
  });

  for (final taskCard in [false, true]) {
    final cardName = taskCard ? 'TaskCard' : 'VideoCard';

    Future<void> mount(WidgetTester tester, VideoFile file) async {
      final Widget card = taskCard
          ? TaskCard(
              key: const ValueKey('same-card'),
              task: TaskInfo(
                id: 'same-task',
                videoId: file.id,
                filename: file.filename,
                inputPath: file.filepath,
                outputPath: '${sourceDirectory.path}/output.mp4',
                config: TranscodeConfig(),
              ),
              detailsInSheet: true,
            )
          : VideoCard(key: const ValueKey('same-card'), video: file);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: AppTheme.dark(glassEffect: 'gray'),
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: Scaffold(body: card),
            ),
          ),
        ),
      );
    }

    testWidgets('$cardName refreshes a reused slot for a different file', (
      tester,
    ) async {
      await mount(tester, files.first);
      await _expectThumbnail(tester, cacheFiles.first.path);
      await mount(tester, files.last);
      await _expectThumbnail(tester, cacheFiles.last.path);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('$cardName loads a video after displaying a source image', (
      tester,
    ) async {
      final image = VideoFile.fromFilepath(photo.path).copyWith(parsed: true);
      await mount(tester, image);
      await _expectThumbnail(tester, photo.path);
      await mount(tester, files.first);
      await _expectThumbnail(tester, cacheFiles.first.path);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
