import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/container_detail_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/thumbnail_service.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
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

class _ContainerState extends AppState {
  _ContainerState(this.files)
    : container = FileContainer(
        id: 'thumbnail-container',
        name: 'Thumbnail container',
        items: [
          for (var i = 0; i < files.length; i++)
            ContainerItem(fileId: files[i].id, index: i + 1),
        ],
      );

  final List<VideoFile> files;
  final FileContainer container;
  final _memoryConfig = _MemoryConfig();

  @override
  ConfigService get configService => _memoryConfig;

  @override
  List<VideoFile> get videos => files;

  @override
  List<FileContainer> get containers => [container];

  @override
  VideoFile? videoById(String id) =>
      files.where((file) => file.id == id).firstOrNull;

  void changeItems(void Function() change) {
    change();
    notifyListeners();
  }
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

Future<void> _loadThumbnails(WidgetTester tester) async {
  // Thumbnail cache and image decoding use real asynchronous filesystem I/O.
  await tester.runAsync(() async {
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
      if (_visibleThumbnails(tester).length == 2) break;
    }
  });
  await tester.pumpAndSettle();
}

void main() {
  late Directory sourceDirectory;
  late _ContainerState state;
  late List<File> cacheFiles;
  bool? oldMobile;

  setUp(() async {
    oldMobile = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
    sourceDirectory = await Directory.systemTemp.createTemp(
      'container_thumbs_',
    );
    final files = [
      for (final id in ['first', 'second'])
        VideoFile(
          id: id,
          filename: '$id.mp4',
          filepath: '${sourceDirectory.path}/$id.mp4',
        ),
    ];
    state = _ContainerState(files);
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
  });

  tearDown(() async {
    state.dispose();
    debugIsMobilePlatformOverride = oldMobile;
    for (final cache in cacheFiles) {
      if (await cache.exists()) await cache.delete();
    }
    await sourceDirectory.delete(recursive: true);
  });

  Future<void> openContainer(WidgetTester tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.dark(glassEffect: 'gray'),
          home: ContainerDetailPage(containerId: state.container.id),
        ),
      ),
    );
    await _loadThumbnails(tester);
    expect(_visibleThumbnails(tester), cacheFiles.map((file) => file.path));
  }

  testWidgets('sorting container files refreshes their thumbnails', (
    tester,
  ) async {
    await openContainer(tester);
    state.changeItems(() {
      state.container.items[0].index = 2;
      state.container.items[1].index = 1;
    });
    await _loadThumbnails(tester);
    expect(
      _visibleThumbnails(tester),
      cacheFiles.reversed.map((file) => file.path),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('removing a file keeps the remaining thumbnail matched', (
    tester,
  ) async {
    await openContainer(tester);
    state.changeItems(() => state.container.items.removeAt(0));
    await tester.pumpAndSettle();
    await tester.runAsync(() => cacheFiles.last.exists());
    await tester.pumpAndSettle();
    expect(_visibleThumbnails(tester), [cacheFiles.last.path]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
