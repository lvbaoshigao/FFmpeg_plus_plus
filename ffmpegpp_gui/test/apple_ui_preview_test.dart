import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/app.dart';
import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _PreviewConfig extends ConfigService {
  final _config = AppConfig()
    ..language = 'zh'
    ..autoCheckUpdate = false
    ..backgroundImage = ''
    ..navStyle = 'liquid'
    ..pillStyle = 'liquid'
    ..cardStyle = 'liquid';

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

class _PreviewState extends AppState {
  _PreviewState(this.files);
  final List<VideoFile> files;
  final _memory = _PreviewConfig();
  @override
  ConfigService get configService => _memory;
  @override
  List<VideoFile> get videos => files;
  @override
  List<VideoFile> get standaloneVideos => files;
  @override
  VideoFile? videoById(String id) {
    for (final file in files) {
      if (file.id == id) return file;
    }
    return null;
  }
}

Future<Uint8List> _mediaFrame(int index) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const size = Size(400, 250);
  final colors = [
    [const Color(0xFFBCD2DB), const Color(0xFF447A7D), const Color(0xFF254E52)],
    [const Color(0xFFE1D0B9), const Color(0xFFB98860), const Color(0xFF796348)],
    [const Color(0xFFD4D2E5), const Color(0xFF8186AC), const Color(0xFF515A7D)],
  ][index];
  canvas.drawRect(Offset.zero & size, Paint()..color = colors[0]);
  canvas.drawCircle(
    const Offset(290, 70),
    28,
    Paint()..color = const Color(0xFFF9E6C1),
  );
  final distant = Path()
    ..moveTo(0, 180)
    ..lineTo(120, 70)
    ..lineTo(250, 195)
    ..lineTo(340, 125)
    ..lineTo(400, 180)
    ..lineTo(400, 250)
    ..lineTo(0, 250)
    ..close();
  canvas.drawPath(distant, Paint()..color = colors[1]);
  final foreground = Path()
    ..moveTo(0, 215)
    ..cubicTo(95, 140, 180, 240, 280, 180)
    ..lineTo(400, 220)
    ..lineTo(400, 250)
    ..lineTo(0, 250)
    ..close();
  canvas.drawPath(foreground, Paint()..color = colors[2]);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(400, 250);
  final bytes = await image
      .toByteData(format: ui.ImageByteFormat.png)
      .timeout(const Duration(seconds: 15));
  image.dispose();
  picture.dispose();
  return bytes!.buffer.asUint8List();
}

Finder _mediaImages() => find.byWidgetPredicate((widget) {
  if (widget is! Image) return false;
  final provider = widget.image;
  return provider is ResizeImage && provider.imageProvider is FileImage;
});

Future<void> _decodeImage(
  ImageProvider<Object> provider,
  ImageConfiguration configuration,
) async {
  final stream = provider.resolve(configuration);
  final ready = Completer<void>();
  final listener = ImageStreamListener(
    (info, _) {
      if (!ready.isCompleted) ready.complete();
      info.dispose();
    },
    onError: (Object error, StackTrace? stack) {
      if (!ready.isCompleted) ready.completeError(error, stack);
    },
  );
  stream.addListener(listener);
  try {
    await ready.future.timeout(const Duration(seconds: 15));
  } finally {
    stream.removeListener(listener);
  }
}

Future<void> _waitForMediaImages(WidgetTester tester) async {
  final elements = _mediaImages().evaluate().toList();
  expect(elements, hasLength(3));
  await tester.runAsync(() async {
    for (final element in elements) {
      final image = element.widget as Image;
      await _decodeImage(image.image, createLocalImageConfiguration(element));
    }
  });
  // A decoded cache entry is insufficient: flush Image's stream callback and paint.
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 10),
  );
  for (final element in elements) {
    final raw = find.descendant(
      of: find.byWidget(element.widget),
      matching: find.byType(RawImage),
    );
    expect(tester.widget<RawImage>(raw).image, isNotNull);
  }
}

Future<void> _writePng(WidgetTester tester, ui.Image image, File output) async {
  await tester.runAsync(() async {
    final bytes = await image
        .toByteData(format: ui.ImageByteFormat.png)
        .timeout(const Duration(seconds: 15));
    expect(bytes, isNotNull);
    await output.writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Future<ui.Image> _capturePreview(
  WidgetTester tester,
  GlobalKey key,
  File output, {
  double pixelRatio = 1,
}) async {
  await _waitForMediaImages(tester);
  expect(tester.takeException(), isNull);
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  expect(boundary.debugNeedsPaint, isFalse);
  final centers = _mediaImages().evaluate().map((element) {
    final center = tester.getCenter(find.byWidget(element.widget));
    return boundary.globalToLocal(center) * pixelRatio;
  }).toList();
  // Capture synchronously after paint. Only native encoding and I/O enter runAsync.
  final image = boundary.toImageSync(pixelRatio: pixelRatio);
  try {
    await tester.runAsync(() async {
      final rgba = (await image
          .toByteData(format: ui.ImageByteFormat.rawRgba)
          .timeout(const Duration(seconds: 15)))!;
      for (var index = 0; index < centers.length; index++) {
        final point = centers[index];
        final offset = (point.dy.floor() * image.width + point.dx.floor()) * 4;
        final channels = List.generate(
          3,
          (channel) => rgba.getUint8(offset + channel),
        )..sort();
        expect(
          channels.last,
          greaterThan(30),
          reason:
              '${output.path}: media $index must paint beyond a black placeholder',
        );
        expect(
          channels.last - channels.first,
          greaterThan(10),
          reason: '${output.path}: media $index must contain its colored frame',
        );
      }
    });
    await _writePng(tester, image, output);
    return image;
  } catch (_) {
    image.dispose();
    rethrow;
  }
}

void main() {
  testWidgets('capture actual media workspace in light and dark layouts', (
    tester,
  ) async {
    final old = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    final temp = Directory.systemTemp.createTempSync('ffmpegpp-ui-preview-');
    final output = Directory('preview/apple-ui')..createSync(recursive: true);
    final files = <VideoFile>[];
    await tester.runAsync(() async {
      const fontPath = '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc';
      if (File(fontPath).existsSync()) {
        final bytes = await File(fontPath).readAsBytes();
        await (FontLoader(
          'PreviewApp',
        )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      }
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      const names = ['片头画面.png', '调色参考.png', '封面素材.png'];
      for (var index = 0; index < names.length; index++) {
        final image = File('${temp.path}/${names[index]}');
        final frame = await _mediaFrame(index);
        await image.writeAsBytes(frame);
        files.add(
          VideoFile(
            id: 'preview-$index',
            filepath: image.path,
            filename: names[index],
            fileMediaType: MediaType.image,
            format: 'png',
            sizeMb: 3.8 + index,
            width: 3840,
            height: 2160,
            resolution: '3840×2160',
            codec: 'PNG',
            parsed: true,
          ),
        );
      }
      // Prime the exact Image.file cache keys before a widget starts decoding in
      // the fake async zone; awaiting that pending entry in runAsync cannot advance it.
      for (final file in files) {
        await _decodeImage(
          ResizeImage(FileImage(File(file.filepath)), width: 264),
          const ImageConfiguration(devicePixelRatio: 1),
        );
      }
    });
    final state = _PreviewState(files);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
      tester.view.reset();
      debugIsMobilePlatformOverride = old;
      await tester.runAsync(() => temp.delete(recursive: true));
    });
    final captures = <ui.Image>[];
    addTearDown(() {
      for (final image in captures) {
        image.dispose();
      }
    });
    for (final brightness in [Brightness.light, Brightness.dark]) {
      state.config.darkMode = brightness == Brightness.dark;
      final captureKey = GlobalKey();
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: RepaintBoundary(
            key: captureKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: brightness == Brightness.dark
                  ? AppTheme.dark(fontFamily: 'PreviewApp')
                  : AppTheme.light(fontFamily: 'PreviewApp'),
              builder: (context, navigator) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(17 / 14),
                  padding: const EdgeInsets.only(top: 24, bottom: 20),
                ),
                child: AppGlassTheme(child: navigator!),
              ),
              home: const AppShell(mobile: true),
            ),
          ),
        ),
      );
      captures.add(
        await _capturePreview(
          tester,
          captureKey,
          File('${temp.path}/mobile-${brightness.name}.png'),
          pixelRatio: 1.5,
        ),
      );
    }
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(const Color(0xFFE6E6EB), BlendMode.src);
    canvas.drawImage(captures[0], const Offset(16, 16), Paint());
    canvas.drawImage(captures[1], const Offset(617, 16), Paint());
    final picture = recorder.endRecording();
    final combined = picture.toImageSync(1218, 1298);
    try {
      await _writePng(
        tester,
        combined,
        File('${output.path}/mobile-light-dark.png'),
      );
    } finally {
      combined.dispose();
      picture.dispose();
    }

    // A regular-width capture uses the real sidebar/workspace, not a mockup.
    await tester.pumpWidget(const SizedBox.shrink());
    debugIsMobilePlatformOverride = false;
    state.config.darkMode = false;
    tester.view.physicalSize = const Size(1280, 900);
    final desktopKey = GlobalKey();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: RepaintBoundary(
          key: desktopKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(fontFamily: 'PreviewApp'),
            builder: (context, navigator) => AppGlassTheme(child: navigator!),
            home: const AppShell(mobile: false),
          ),
        ),
      ),
    );
    final desktop = await _capturePreview(
      tester,
      desktopKey,
      File('${output.path}/desktop-light.png'),
    );
    expect(
      Size(desktop.width.toDouble(), desktop.height.toDouble()),
      const Size(1280, 900),
    );
    desktop.dispose();
  }, timeout: const Timeout(Duration(minutes: 2)));
}
