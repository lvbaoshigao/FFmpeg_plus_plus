import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/static_file_image.dart';
import 'package:ffmpegpp_gui/widgets/wallpaper_background.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'helpers/wallpaper_wait.dart';

class _WallpaperState extends AppState {
  final _fixture = AppConfig()
    ..autoCheckUpdate = false
    ..glassBlur = 0
    ..cardStyle = 'gray'
    ..menuStyle = 'gray'
    ..pillStyle = 'gray';
  @override
  AppConfig get config => _fixture;
}

Future<Uint8List> _png([Color color = Colors.blue]) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(color, ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(12, 8);
  picture.dispose();
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}

Future<void> _deleted(String snapshot) async {
  for (var i = 0; i < 100 && await File(snapshot).parent.exists(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(await File(snapshot).parent.exists(), isFalse);
}

void main() {
  setUp(() => WallpaperSnapshotCache.clear());
  tearDown(() {
    WallpaperSnapshotCache.clear();
    WallpaperBlurCache.release();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  testWidgets(
    'concurrent admissions share one private snapshot and sync lease',
    (tester) async {
      await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'wallpaper-share-',
        );
        try {
          final file = File('${directory.path}/wallpaper.png');
          await file.writeAsBytes(await _png());
          final leases = await Future.wait([
            WallpaperSnapshotCache.acquire(file.path),
            WallpaperSnapshotCache.acquire(file.path),
          ]);
          expect(leases.every((lease) => lease != null), isTrue);
          final first = leases[0]!;
          final second = leases[1]!;
          expect(first.path, isNot(file.path));
          expect(second.path, first.path);
          final immediate = WallpaperSnapshotCache.tryAcquire(file.path)!;
          expect(immediate.path, first.path);
          final privatePath = first.path;
          await first.release();
          expect(await File(privatePath).exists(), isTrue);
          await second.release();
          expect(await File(privatePath).exists(), isTrue);
          WallpaperSnapshotCache.clear();
          expect(await File(privatePath).exists(), isTrue);
          await immediate.release();
          await _deleted(privatePath);
          await immediate.release(); // Idempotent release never underflows.
        } finally {
          WallpaperSnapshotCache.clear();
          await directory.delete(recursive: true);
        }
      });
    },
  );

  testWidgets('changed source gets new admission while old lease stays valid', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp(
        'wallpaper-change-',
      );
      try {
        final file = File('${directory.path}/wallpaper.png');
        await file.writeAsBytes(await _png());
        final first = (await WallpaperSnapshotCache.acquire(file.path))!;
        final modified = await file.lastModified();
        await file.writeAsBytes(await _png(Colors.red));
        await file.setLastModified(modified.add(const Duration(seconds: 2)));
        expect(WallpaperSnapshotCache.tryAcquire(file.path), isNull);
        final second = (await WallpaperSnapshotCache.acquire(file.path))!;
        expect(second.path, isNot(first.path));
        expect(await File(first.path).exists(), isTrue);
        WallpaperSnapshotCache.clear();
        await first.release();
        await second.release();
        await _deleted(first.path);
        await _deleted(second.path);
      } finally {
        WallpaperSnapshotCache.clear();
        await directory.delete(recursive: true);
      }
    });
  });

  testWidgets(
    'clear detaches active leases and a fresh caller gets a new file',
    (tester) async {
      await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'wallpaper-clear-',
        );
        try {
          final file = File('${directory.path}/wallpaper.png');
          await file.writeAsBytes(await _png());
          final old = (await WallpaperSnapshotCache.acquire(file.path))!;
          WallpaperSnapshotCache.clear();
          expect(await File(old.path).exists(), isTrue);
          expect(WallpaperSnapshotCache.tryAcquire(file.path), isNull);
          final fresh = (await WallpaperSnapshotCache.acquire(file.path))!;
          expect(fresh.path, isNot(old.path));
          await old.release();
          await _deleted(old.path);
          expect(await File(fresh.path).exists(), isTrue);
          WallpaperSnapshotCache.clear();
          await fresh.release();
          await _deleted(fresh.path);
        } finally {
          WallpaperSnapshotCache.clear();
          await directory.delete(recursive: true);
        }
      });
    },
  );

  testWidgets(
    'clear does not let an old pending admission capture new callers',
    (tester) async {
      await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'wallpaper-pending-',
        );
        try {
          final file = File('${directory.path}/wallpaper.png');
          await file.writeAsBytes(await _png());
          final abandoned = WallpaperSnapshotCache.acquire(file.path);
          WallpaperSnapshotCache.clear();
          final fresh = WallpaperSnapshotCache.acquire(file.path);
          final results = await Future.wait([abandoned, fresh]);
          expect(results[0], isNull);
          expect(results[1], isNotNull);
          WallpaperSnapshotCache.clear();
          await results[1]!.release();
          await _deleted(results[1]!.path);
        } finally {
          WallpaperSnapshotCache.clear();
          await directory.delete(recursive: true);
        }
      });
    },
  );

  testWidgets('capacity does not evict an active or undelivered snapshot', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp(
        'wallpaper-capacity-',
      );
      try {
        final bytes = await _png();
        final files = [
          for (var i = 0; i < 5; i++)
            File('${directory.path}/wallpaper-$i.png'),
        ];
        for (final file in files) {
          await file.writeAsBytes(bytes);
        }
        final leases = await Future.wait([
          for (final file in files) WallpaperSnapshotCache.acquire(file.path),
        ]);
        expect(leases.every((lease) => lease != null), isTrue);
        for (var i = 0; i < files.length; i++) {
          final extra = WallpaperSnapshotCache.tryAcquire(files[i].path);
          expect(extra, isNotNull);
          expect(extra!.path, leases[i]!.path);
          await extra.release();
        }
        WallpaperSnapshotCache.clear();
        for (final lease in leases) {
          await lease!.release();
          await _deleted(lease.path);
        }
      } finally {
        WallpaperSnapshotCache.clear();
        await directory.delete(recursive: true);
      }
    });
  });

  testWidgets('a viewport retries admission cancelled by cache clearing', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'wallpaper-pressure-',
    );
    final file = File('${directory.path}/wallpaper.png');
    await tester.runAsync(() async => file.writeAsBytes(await _png()));
    final state = _WallpaperState();
    state.config.backgroundImage = file.path;
    try {
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: const MaterialApp(
            home: WallpaperBackground(child: SizedBox.shrink()),
          ),
        ),
      );
      expect(find.byType(Image), findsNothing);
      // No real I/O has completed: clearing must cancel this admission, then
      // allow the still-visible viewport to recover without a source rewrite.
      WallpaperSnapshotCache.clear();
      await waitForAdmittedWallpaper(tester, file.path);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      state.dispose();
      directory.deleteSync(recursive: true);
    }
  });

  testWidgets('invalid admission stops after a cancelled load is retried', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('wallpaper-invalid-');
    final file = File('${directory.path}/wallpaper.png')
      ..writeAsBytesSync([1, 2, 3]);
    final state = _WallpaperState();
    state.config.backgroundImage = file.path;
    try {
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: const MaterialApp(
            home: WallpaperBackground(child: SizedBox.shrink()),
          ),
        ),
      );
      WallpaperSnapshotCache.clear();
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(find.byType(Image), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      state.dispose();
      directory.deleteSync(recursive: true);
    }
  });

  testWidgets(
    'pushed routes reuse the decoded wallpaper in their first frame',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 600);
      addTearDown(tester.view.reset);
      final directory = Directory.systemTemp.createTempSync('wallpaper-route-');
      addTearDown(() {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      });
      final file = File('${directory.path}/wallpaper.png');
      await tester.runAsync(() async => file.writeAsBytes(await _png()));
      final state = _WallpaperState();
      addTearDown(state.dispose);
      state.config.backgroundImage = file.path;
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            home: WallpaperBackground(
              child: Scaffold(
                backgroundColor: Colors.transparent,
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push<void>(
                      PageRouteBuilder<void>(
                        transitionDuration: Duration.zero,
                        reverseTransitionDuration: Duration.zero,
                        pageBuilder: (_, _, _) => WallpaperBackground(
                          child: Scaffold(
                            backgroundColor: Colors.transparent,
                            body: Builder(
                              builder: (context) => TextButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text('Back'),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await waitForAdmittedWallpaper(tester, file.path);
      final provider = tester.widget<Image>(find.byType(Image)).image;
      final rootImage = tester.widget<RawImage>(find.byType(RawImage)).image!;
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.text('Open'));
        await tester.pump();
        expect(tester.widget<Image>(find.byType(Image)).image, provider);
        final routeImage = tester.widget<RawImage>(find.byType(RawImage)).image;
        expect(routeImage, isNotNull);
        expect(routeImage!.isCloneOf(rootImage), isTrue);
        await tester.tap(find.text('Back'));
        await tester.pumpAndSettle();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      WallpaperSnapshotCache.clear();
      WallpaperBlurCache.release();
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
