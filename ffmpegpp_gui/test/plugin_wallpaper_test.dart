import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/plugins/plugin_wallpaper.dart';
import 'package:ffmpegpp_gui/services/wallpaper/wallpaper_import.dart';
import 'package:flutter_test/flutter_test.dart';

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xff123456), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'wallpaper references reject paths, URIs, devices and extra settings',
    () {
      for (final path in [
        '../a.png',
        '/a.png',
        'C:/a.png',
        'a//b.png',
        'a/./b.png',
        'https://example.org/a.png',
        'a.gif',
        'xpng',
        'con.png',
        'a/nul.jpg',
        'a.png/../b.png',
      ]) {
        expect(
          () => PluginWallpaperReference.fromJson({'path': path}),
          throwsFormatException,
          reason: path,
        );
      }
      expect(
        () => PluginWallpaperReference.fromJson({'path': 'a.png', 'url': 'x'}),
        throwsFormatException,
      );
      expect(
        PluginWallpaperReference.fromJson({'path': 'assets/a.WEBP'}).path,
        'assets/a.WEBP',
      );
    },
  );

  test(
    'real decode optimizes to host PNG and preview writes no files',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'plugin-wallpaper-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final prepared = await WallpaperImportService.prepare(
        await _png(400, 200),
        fileName: 'asset.png',
        maxWidth: 100,
        maxHeight: 80,
      );
      expect((prepared.width, prepared.height), (100, 50));
      expect(directory.listSync(), isEmpty);
      final path = await WallpaperImportService.save(
        prepared,
        directory: directory,
      );
      expect(path, startsWith(directory.path));
      expect(File(path).readAsBytesSync(), prepared.pngBytes);
      expect(
        await WallpaperImportService.save(prepared, directory: directory),
        path,
      );
      expect(directory.listSync(), hasLength(1));
      expect(await WallpaperImportService.validateFile(path), isTrue);
    },
  );

  test('extension, magic, actual decoding and byte budget all apply', () async {
    final png = await _png(2, 2);
    for (final name in ['image.jpg', 'image.webp', 'image.svg']) {
      await expectLater(
        WallpaperImportService.prepare(
          png,
          fileName: name,
          maxWidth: 100,
          maxHeight: 100,
        ),
        throwsA(isA<WallpaperImportException>()),
      );
    }
    await expectLater(
      WallpaperImportService.prepare(
        Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]),
        fileName: 'broken.png',
        maxWidth: 100,
        maxHeight: 100,
      ),
      throwsA(isA<WallpaperImportException>()),
    );
    await expectLater(
      WallpaperImportService.prepare(
        png,
        fileName: 'a.png',
        maxWidth: 100,
        maxHeight: 100,
        maxBytes: 1,
      ),
      throwsA(isA<WallpaperImportException>()),
    );
    await expectLater(
      WallpaperImportService.readBounded(
        Stream.fromIterable([
          [1, 2],
          [3, 4],
        ]),
        maxBytes: 3,
      ),
      throwsA(isA<WallpaperImportException>()),
    );
    expect(
      await WallpaperImportService.readBounded(
        Stream.fromIterable([
          [1, 2],
          [3],
        ]),
        maxBytes: 3,
      ),
      [1, 2, 3],
    );
  });

  test('JPEG and WebP are actually decoded and re-encoded as PNG', () async {
    final fixtures = {
      'still.jpg':
          '/9j/4AAQSkZJRgABAgAAAQABAAD//gAQTGF2YzYxLjE5LjEwMQD/2wBDAAgEBAQEBAUFBQUFBQYGBgYGBgYGBgYGBgYHBwcICAgHBwcGBgcHCAgICAkJCQgICAgJCQoKCgwMCwsODg4RERT/xABMAAEBAAAAAAAAAAAAAAAAAAAABwEBAQAAAAAAAAAAAAAAAAAABQcQAQAAAAAAAAAAAAAAAAAAAAARAQAAAAAAAAAAAAAAAAAAAAD/wAARCAACAAIDASIAAhEAAxEA/9oADAMBAAIRAxEAPwCOAL+Lf//Z',
      'still.webp':
          'UklGRjgAAABXRUJQVlA4ICwAAACQAQCdASoCAAIAAgA0JaACdLoAA5gA/vmTb/+QH/+QH/+QH/8gP+IXeyAwAA==',
    };
    for (final entry in fixtures.entries) {
      final prepared = await WallpaperImportService.prepare(
        base64Decode(entry.value),
        fileName: entry.key,
        maxWidth: 100,
        maxHeight: 100,
      );
      expect((prepared.width, prepared.height), (2, 2));
      expect(prepared.pngBytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    }
  });

  test('small valid APNG is still rejected for plugin wallpapers', () async {
    final bytes = await File(
      'test/services/fixtures/animated_400x200.png',
    ).readAsBytes();
    await expectLater(
      validatePluginWallpaperBytes(bytes, path: 'animated.png'),
      throwsA(isA<WallpaperImportException>()),
    );
    expect(
      await WallpaperImportService.validateFile(
        'test/services/fixtures/animated_400x200.png',
      ),
      isTrue,
    );
    expect(
      await WallpaperImportService.validateFile(
        'test/services/fixtures/animated_over_budget.png',
      ),
      isFalse,
    );
  });

  test(
    'metadata source pixel budget rejects huge dimensions before decoding',
    () async {
      final png = Uint8List.fromList(await _png(2, 2));
      // PNG width and height are metadata; invalid CRC must not make this pass.
      final data = ByteData.sublistView(png);
      data.setUint32(16, 100000, Endian.big);
      data.setUint32(20, 100000, Endian.big);
      await expectLater(
        validatePluginWallpaperBytes(png, path: 'huge.png'),
        throwsA(isA<WallpaperImportException>()),
      );
    },
  );

  test(
    'legacy animation frame and cumulative pixel limits are independent',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'wallpaper-frame-budget-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      Uint8List gif(int frameCount, int side) => Uint8List.fromList([
        71,
        73,
        70,
        56,
        57,
        97,
        side & 255,
        side >> 8,
        side & 255,
        side >> 8,
        128,
        0,
        0,
        0,
        0,
        255,
        255,
        0,
        0,
        for (var frame = 0; frame < frameCount; frame++) ...[
          33,
          249,
          4,
          0,
          10,
          0,
          0,
          0,
          44,
          0,
          0,
          0,
          0,
          1,
          0,
          1,
          0,
          0,
          2,
          2,
          68,
          1,
          0,
        ],
        59,
      ]);
      final file = File('${directory.path}/bounded.gif');
      await file.writeAsBytes(gif(60, 1));
      expect(await WallpaperImportService.validateFile(file.path), isTrue);
      await file.writeAsBytes(gif(61, 1));
      expect(await WallpaperImportService.validateFile(file.path), isFalse);
      await file.writeAsBytes(gif(32, 1000));
      expect(await WallpaperImportService.validateFile(file.path), isTrue);
      await file.writeAsBytes(gif(34, 1000));
      expect(await WallpaperImportService.validateFile(file.path), isFalse);
    },
  );

  test('old paths are revalidated after the same file changes', () async {
    final directory = Directory.systemTemp.createTempSync(
      'wallpaper-admission-',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/old.png');
    await file.writeAsBytes(await _png(2, 2));
    expect(await WallpaperImportService.validateFile(file.path), isTrue);
    await file.writeAsBytes([1, 2, 3]);
    expect(await WallpaperImportService.validateFile(file.path), isFalse);
    await file.writeAsBytes(await _png(3, 3));
    expect(await WallpaperImportService.validateFile(file.path), isTrue);
  });

  test(
    'validated snapshots own exact admitted bytes and clean up independently',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'wallpaper-snapshot-test-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final original = File('${directory.path}/source.png');
      await original.writeAsBytes(await _png(4, 4));
      final snapshot = (await WallpaperImportService.snapshotFile(
        original.path,
      ))!;
      final parent = File(snapshot.path).parent;
      expect(snapshot.path, isNot(original.path));
      await original.writeAsBytes([1, 2, 3]);
      expect(await WallpaperImportService.validateFile(snapshot.path), isTrue);
      await snapshot.dispose();
      await snapshot.dispose();
      expect(await parent.exists(), isFalse);
      final animated = await WallpaperImportService.snapshotFile(
        'test/services/fixtures/animated_400x200.png',
      );
      expect(animated, isNotNull);
      expect(
        await File(animated!.path).readAsBytes(),
        await File('test/services/fixtures/animated_400x200.png').readAsBytes(),
      );
      final animatedParent = File(animated.path).parent;
      await animated.dispose();
      expect(await animatedParent.exists(), isFalse);
    },
  );

  test('host output does not follow an existing symbolic link', () async {
    if (Platform.isWindows) return;
    final directory = Directory.systemTemp.createTempSync('wallpaper-link-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final prepared = await WallpaperImportService.prepare(
      await _png(2, 2),
      fileName: 'a.png',
      maxWidth: 2,
      maxHeight: 2,
    );
    final path = await WallpaperImportService.save(
      prepared,
      directory: directory,
    );
    final victim = File('${directory.path}/user.txt')
      ..writeAsStringSync('keep');
    File(path).deleteSync();
    Link(path).createSync(victim.path);
    await expectLater(
      WallpaperImportService.save(prepared, directory: directory),
      throwsA(isA<WallpaperImportException>()),
    );
    expect(victim.readAsStringSync(), 'keep');
  });
}
