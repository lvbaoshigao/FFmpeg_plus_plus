import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/settings_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/static_file_image.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/wallpaper_background.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _WallpaperState extends AppState {
  final _fixture = AppConfig()
    ..autoCheckUpdate = false
    ..language = 'en'
    ..disableAnimations = true
    ..glassBlur = 0
    ..cardStyle = 'gray'
    ..menuStyle = 'gray'
    ..pillStyle = 'gray';

  @override
  AppConfig get config => _fixture;
}

// Only the source file is controlled. Private snapshots and Flutter's decoder
// still use real files, so the assertions cover actual decoded image sharing.
class _ControlledFile implements File {
  _ControlledFile(this.source, {this.readGate}) : metadata = source.statSync();

  final File source;
  final FileStat metadata;
  final Completer<void>? readGate;
  final events = StreamController<FileSystemEvent>.broadcast();
  int reads = 0;

  @override
  String get path => source.path;

  @override
  Uri get uri => source.uri;

  @override
  FileStat statSync() => metadata;

  @override
  Future<int> length() => source.length();

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      source.open(mode: mode);

  @override
  Stream<List<int>> openRead([int? start, int? end]) async* {
    reads++;
    if (readGate case final gate?) await gate.future;
    yield* source.openRead(start, end);
  }

  @override
  Stream<FileSystemEvent> watch({
    int events = FileSystemEvent.all,
    bool recursive = false,
  }) => this.events.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _WallpaperIOOverrides extends IOOverrides {
  _WallpaperIOOverrides(this.source);

  final _ControlledFile source;

  @override
  File createFile(String path) =>
      path == source.path ? source : super.createFile(path);
}

Future<Uint8List> _png() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(Colors.blue, ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(256, 144);
  picture.dispose();
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}

Finder get _thumbnailBox => find.byWidgetPredicate(
  (widget) => widget is SizedBox && widget.width == 92 && widget.height == 62,
);

Finder get _thumbnail =>
    find.descendant(of: _thumbnailBox, matching: find.byType(Image));

Finder _background(String path) => find.byKey(ValueKey(path));

bool _hasPixels(Finder image) => find
    .descendant(of: image, matching: find.byType(RawImage))
    .evaluate()
    .any((element) => (element.widget as RawImage).image != null);

ui.Image _pixels(WidgetTester tester, Finder image) => tester
    .widget<RawImage>(
      find.descendant(of: image, matching: find.byType(RawImage)),
    )
    .image!;

String _snapshotPath(WidgetTester tester, Finder image) {
  final provider = tester.widget<Image>(image).image as ResizeImage;
  return (provider.imageProvider as FileImage).file.path;
}

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < const Duration(seconds: 10)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (ready()) return;
  }
  fail('The wallpaper lifecycle operation did not finish.');
}

Future<void> _pumpHost(
  WidgetTester tester,
  AppState state, {
  bool withBackground = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 1100);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: AppTheme.dark(glassEffect: 'gray'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: withBackground
            ? const WallpaperBackground(child: SettingsPage())
            : const SettingsPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _selectSection(WidgetTester tester, String section) async {
  await tester.tap(find.byKey(ValueKey('settings_section_$section')));
  await tester.pumpAndSettle();
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 20)),
  );
  await tester.pump();
}

void main() {
  late Directory directory;
  late File file;
  late _WallpaperState state;

  setUp(() {
    debugIsMobilePlatformOverride = false;
    WallpaperSnapshotCache.clear();
    WallpaperBlurCache.release();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    directory = Directory.systemTemp.createTempSync('settings-wallpaper-');
    file = File('${directory.path}/wallpaper.png');
    state = _WallpaperState();
    state.config.backgroundImage = file.path;
  });

  tearDown(() {
    state.dispose();
    WallpaperSnapshotCache.clear();
    WallpaperBlurCache.release();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    debugIsMobilePlatformOverride = null;
    directory.deleteSync(recursive: true);
  });

  testWidgets('settings reuses root pixels and releases only its own lease', (
    tester,
  ) async {
    await tester.runAsync(() async => file.writeAsBytes(await _png()));
    late final String snapshot;
    try {
      await _pumpHost(tester, state);
      final background = _background(file.path);
      await _waitFor(tester, () => _hasPixels(background));
      final provider = tester.widget<Image>(background).image;
      final key = await provider.obtainKey(ImageConfiguration.empty);
      final rootPixels = _pixels(tester, background);
      final cacheBytes = PaintingBinding.instance.imageCache.currentSizeBytes;
      snapshot = _snapshotPath(tester, background);

      for (var i = 0; i < 2; i++) {
        await _selectSection(tester, 'appearance');
        await _waitFor(tester, () => _hasPixels(_thumbnail));
        final thumbnail = tester.widget<Image>(_thumbnail);
        expect(tester.getSize(_thumbnailBox), const Size(92, 62));
        expect(thumbnail.fit, BoxFit.cover);
        expect(thumbnail.image, provider);
        expect(await thumbnail.image.obtainKey(ImageConfiguration.empty), key);
        expect(_pixels(tester, _thumbnail).isCloneOf(rootPixels), isTrue);
        expect(_snapshotPath(tester, _thumbnail), snapshot);
        expect(
          PaintingBinding.instance.imageCache.currentSizeBytes,
          cacheBytes,
        );

        await _selectSection(tester, 'general');
        expect(_thumbnailBox, findsNothing);
        expect(File(snapshot).existsSync(), isTrue);
        expect(_pixels(tester, background).isCloneOf(rootPixels), isTrue);
      }
      expect(tester.takeException(), isNull);
    } finally {
      await _unmount(tester);
    }
    await _waitFor(tester, () => !File(snapshot).parent.existsSync());
  });

  testWidgets('unmounting a pending settings preview releases its late lease', (
    tester,
  ) async {
    await tester.runAsync(() async => file.writeAsBytes(await _png()));
    final gate = Completer<void>();
    final controlled = _ControlledFile(file, readGate: gate);
    await IOOverrides.runWithIOOverrides(() async {
      try {
        await _pumpHost(tester, state);
        await _selectSection(tester, 'appearance');
        await _waitFor(tester, () => controlled.reads == 1);
        await _selectSection(tester, 'general');
        gate.complete();
        await _waitFor(tester, () => _hasPixels(_background(file.path)));
        final snapshot = _snapshotPath(tester, _background(file.path));
        expect(File(snapshot).existsSync(), isTrue);
        expect(controlled.reads, 1, reason: 'Both owners join one admission.');
        await _unmount(tester);
        await _waitFor(tester, () => !File(snapshot).parent.existsSync());
        expect(tester.takeException(), isNull);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await _unmount(tester);
        await tester.runAsync(controlled.events.close);
      }
    }, _WallpaperIOOverrides(controlled));
  });

  testWidgets('settings retries a pending admission cancelled by cache clear', (
    tester,
  ) async {
    await tester.runAsync(() async => file.writeAsBytes(await _png()));
    final gate = Completer<void>();
    final controlled = _ControlledFile(file, readGate: gate);
    await IOOverrides.runWithIOOverrides(() async {
      try {
        await _pumpHost(tester, state);
        await _selectSection(tester, 'appearance');
        await _waitFor(tester, () => controlled.reads == 1);
        WallpaperSnapshotCache.clear();
        gate.complete();
        await _waitFor(
          tester,
          () => _hasPixels(_background(file.path)) && _hasPixels(_thumbnail),
        );
        expect(controlled.reads, 2);
        expect(
          _snapshotPath(tester, _thumbnail),
          _snapshotPath(tester, _background(file.path)),
        );
        expect(
          _pixels(
            tester,
            _thumbnail,
          ).isCloneOf(_pixels(tester, _background(file.path))),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await _unmount(tester);
        await tester.runAsync(controlled.events.close);
      }
    }, _WallpaperIOOverrides(controlled));
  });

  testWidgets(
    'invalid settings admission stops after a cancelled load retries',
    (tester) async {
      file.writeAsBytesSync([1, 2, 3]);
      final gate = Completer<void>();
      final controlled = _ControlledFile(file, readGate: gate);
      await IOOverrides.runWithIOOverrides(() async {
        try {
          await _pumpHost(tester, state, withBackground: false);
          await _selectSection(tester, 'appearance');
          await _waitFor(tester, () => controlled.reads == 1);
          WallpaperSnapshotCache.clear();
          gate.complete();
          await _waitFor(tester, () => controlled.reads >= 2);
          for (var i = 0; i < 10; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(controlled.reads, 2);
          expect(_thumbnailBox, findsOneWidget);
          expect(_thumbnail, findsNothing);
          expect(tester.binding.hasScheduledFrame, isFalse);
          expect(tester.takeException(), isNull);
        } finally {
          if (!gate.isCompleted) gate.complete();
          await _unmount(tester);
          await tester.runAsync(controlled.events.close);
        }
      }, _WallpaperIOOverrides(controlled));
    },
  );

  testWidgets('watch invalidation rechecks an unchanged cached file identity', (
    tester,
  ) async {
    final original = (await tester.runAsync(_png))!;
    file.writeAsBytesSync(original);
    final controlled = _ControlledFile(file);
    await IOOverrides.runWithIOOverrides(() async {
      WallpaperSnapshotLease? keeper;
      try {
        keeper = await tester.runAsync<WallpaperSnapshotLease?>(
          () => WallpaperSnapshotCache.acquire(file.path),
        );
        final oldSnapshot = keeper!.path;
        await _pumpHost(tester, state, withBackground: false);
        await _selectSection(tester, 'appearance');
        await _waitFor(tester, () => _hasPixels(_thumbnail));
        expect(_snapshotPath(tester, _thumbnail), oldSnapshot);
        expect(controlled.reads, 1);

        // Freeze metadata and replay a watch event, including a corrupt image
        // with the same size. A plain acquire would incorrectly reuse _ready.
        final corrupt = Uint8List.fromList(original)..[0] = 0;
        file.writeAsBytesSync(corrupt);
        controlled.events.add(FileSystemModifyEvent(file.path, false, true));
        await _waitFor(tester, () => controlled.reads >= 2);
        expect(_thumbnail, findsNothing);
        expect(File(oldSnapshot).existsSync(), isTrue);

        file.writeAsBytesSync(original);
        controlled.events.add(FileSystemModifyEvent(file.path, false, true));
        await _waitFor(tester, () => _hasPixels(_thumbnail));
        final freshSnapshot = _snapshotPath(tester, _thumbnail);
        expect(freshSnapshot, isNot(oldSnapshot));
        final oldKeeper = keeper;
        keeper = null;
        await tester.runAsync(oldKeeper.release);
        await _waitFor(tester, () => !File(oldSnapshot).parent.existsSync());
        expect(File(freshSnapshot).existsSync(), isTrue);
        await _unmount(tester);
        await _waitFor(tester, () => !File(freshSnapshot).parent.existsSync());
        expect(tester.takeException(), isNull);
      } finally {
        final pendingKeeper = keeper;
        keeper = null;
        if (pendingKeeper != null) {
          await tester.runAsync(pendingKeeper.release);
        }
        await _unmount(tester);
        await tester.runAsync(controlled.events.close);
      }
    }, _WallpaperIOOverrides(controlled));
  }, timeout: const Timeout(Duration(seconds: 45)));
}
