import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/app.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_alert_dialog.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'helpers/wallpaper_wait.dart';

const double _pixelRatio = 2;

Future<String?> _loadPreviewFont() async {
  final fonts = [
    if (Platform.isWindows)
      '${Platform.environment['WINDIR'] ?? 'C:/Windows'}/Fonts/msyh.ttc',
    if (Platform.isWindows)
      '${Platform.environment['WINDIR'] ?? 'C:/Windows'}/Fonts/segoeui.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/System/Library/Fonts/Supplemental/Arial.ttf',
  ];
  for (final path in fonts) {
    final font = File(path);
    if (!await font.exists()) continue;
    final bytes = await font.readAsBytes();
    await (FontLoader(
      'PreviewUI',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    return 'PreviewUI';
  }
  return null;
}

Future<Uint8List> _makeBackdrop() async {
  const sourceSize = Size(786, 1704);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final bounds = Offset.zero & sourceSize;
  canvas.drawRect(
    bounds,
    Paint()
      ..shader = ui.Gradient.linear(
        const Offset(0, 0),
        const Offset(786, 1704),
        const [Color(0xFF11172A), Color(0xFF203B4D), Color(0xFF221B32)],
        [0, 0.5, 1],
      ),
  );
  canvas.drawCircle(
    const Offset(130, 265),
    330,
    Paint()
      ..shader = ui.Gradient.radial(const Offset(130, 265), 330, [
        const Color(0xFFDF68A0).withValues(alpha: 0.76),
        const Color(0xFFDF68A0).withValues(alpha: 0),
      ]),
  );
  canvas.drawCircle(
    const Offset(700, 800),
    470,
    Paint()
      ..shader = ui.Gradient.radial(const Offset(700, 800), 470, [
        const Color(0xFF43C5BD).withValues(alpha: 0.62),
        const Color(0xFF43C5BD).withValues(alpha: 0),
      ]),
  );
  canvas.drawCircle(
    const Offset(310, 1450),
    390,
    Paint()
      ..shader = ui.Gradient.radial(const Offset(310, 1450), 390, [
        const Color(0xFFE6A85F).withValues(alpha: 0.5),
        const Color(0xFFE6A85F).withValues(alpha: 0),
      ]),
  );
  // Cross the navigation's footprint with recognisable detail so captures can
  // distinguish live frost from an opaque, uniformly tinted container.
  for (var i = 0; i < 3; i++) {
    final ribbon = Path()
      ..moveTo(-60, 1520 + i * 47.0)
      ..cubicTo(
        170,
        1410 + i * 47.0,
        430,
        1710 + i * 30.0,
        850,
        1510 + i * 40.0,
      );
    canvas.drawPath(
      ribbon,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 28
        ..color = const [
          Color(0xFF66BEB6),
          Color(0xFF8B9BCB),
          Color(0xFFD1A6B9),
        ][i].withValues(alpha: 0.28),
    );
    canvas.drawPath(
      ribbon,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white.withValues(alpha: 0.22),
    );
  }
  final artPaint = Paint();
  final art = RRect.fromRectAndRadius(
    const Rect.fromLTWH(54, 320, 315, 205),
    const Radius.circular(34),
  );
  artPaint.shader = ui.Gradient.linear(
    const Offset(54, 320),
    const Offset(369, 525),
    const [Color(0xFFF1A167), Color(0xFFC45F8D), Color(0xFF684B99)],
    [0, 0.56, 1],
  );
  canvas.drawRRect(art, artPaint);
  canvas.drawCircle(
    const Offset(290, 378),
    30,
    Paint()..color = const Color(0xFFFFE4A9).withValues(alpha: 0.9),
  );
  final hill = Path()
    ..moveTo(54, 470)
    ..cubicTo(150, 385, 218, 525, 369, 423)
    ..lineTo(369, 525)
    ..lineTo(54, 525)
    ..close();
  canvas.drawPath(
    hill,
    Paint()..color = const Color(0xFF347E71).withValues(alpha: 0.86),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(786, 1704);
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

Future<Uint8List> _makeFlatBackdrop() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(const Color(0xFF24252A), BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(786, 1704);
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

class _PreviewState extends AppState {
  void refresh() => notifyListeners();
}

void main() {
  testWidgets('renders distinct live mobile glass previews', (tester) async {
    tester.view.physicalSize = const Size(786, 1704);
    tester.view.devicePixelRatio = _pixelRatio;
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
    addTearDown(tester.view.reset);

    final oldPlatformOverride = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
    final temp = Directory.systemTemp.createTempSync(
      'ffmpegpp-mobile-preview-',
    );
    final state = _PreviewState();
    final captureKey = GlobalKey();
    addTearDown(() async {
      debugIsMobilePlatformOverride = oldPlatformOverride;
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
      if (temp.existsSync()) await temp.delete(recursive: true);
    });

    final wallpaper = File('${temp.path}/generated_mobile_wallpaper.png');
    final flatBackground = File('${temp.path}/generated_mobile_solid.png');
    String? previewFont;
    final inputsSaved = await tester.runAsync(() async {
      previewFont = await _loadPreviewFont();
      await wallpaper.writeAsBytes(await _makeBackdrop());
      await flatBackground.writeAsBytes(await _makeFlatBackdrop());
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      return true;
    });
    expect(inputsSaved, isTrue);
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    final preloadContext = tester.element(find.byType(SizedBox).last);
    await tester.runAsync(() async {
      for (final source in [wallpaper, flatBackground]) {
        await precacheImage(
          wallpaperImageProvider(source.path, 393, 852, _pixelRatio),
          preloadContext,
        );
      }
    });
    state.config
      ..darkMode = true
      ..language = 'en'
      ..backgroundImage = wallpaper.absolute.path
      ..backgroundOpacity = 1
      ..pillStyle = 'liquid'
      ..navStyle = 'liquid'
      ..cardStyle = 'liquid'
      ..menuStyle = 'liquid'
      ..cardOpacity = 0.76
      ..glassClarity = 0.66
      ..glassBlur = 9
      ..glassHighlight = 1.1
      ..glassEdge = 1.15;

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: RepaintBoundary(
          key: captureKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.dark(fontFamily: previewFont ?? ''),
            builder: (context, child) => AppGlassTheme(child: child!),
            home: const AppShell(mobile: true),
          ),
        ),
      ),
    );
    await waitForAdmittedWallpaper(tester, wallpaper.absolute.path);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.text('Projects'), findsWidgets);
    // The library draws inactive and active content layers for its lens, while
    // exposing exactly one accessible destination for each logical tab.
    final queue = find.bySemanticsLabel('Queue');
    expect(queue, findsOneWidget);
    expect(queue.hitTestable(), findsOneWidget);
    expect(find.text('Queue'), findsWidgets);
    expect(find.byType(glass.GlassTabBar), findsOneWidget);
    expect(tester.takeException(), isNull);

    final renderBoundary =
        captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;

    Future<Uint8List> capture({Rect? region}) async {
      final image = renderBoundary.toImageSync(pixelRatio: _pixelRatio);
      ui.Image output = image;
      if (region != null) {
        output = (() {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          final width = (region.width * _pixelRatio).ceil();
          final height = (region.height * _pixelRatio).ceil();
          canvas.drawImageRect(
            image,
            Rect.fromLTWH(
              region.left * _pixelRatio,
              region.top * _pixelRatio,
              width.toDouble(),
              height.toDouble(),
            ),
            Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
            Paint(),
          );
          final picture = recorder.endRecording();
          try {
            return picture.toImageSync(width, height);
          } finally {
            picture.dispose();
          }
        })();
      }
      final data = await tester.runAsync(
        () => output.toByteData(format: ui.ImageByteFormat.png),
      );
      final bytes = data!.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      if (!identical(output, image)) output.dispose();
      image.dispose();
      return bytes;
    }

    Future<void> savePreview(String filename, Uint8List bytes) async {
      final saved = await tester.runAsync(() async {
        final output = Directory('preview')..createSync(recursive: true);
        await File.fromUri(output.uri.resolve(filename)).writeAsBytes(bytes);
        return true;
      });
      expect(saved, isTrue);
    }

    final wallpaperPreview = await capture();
    await savePreview('mobile-glass-wallpaper.png', wallpaperPreview);
    final viewport = MediaQuery.sizeOf(tester.element(find.byType(AppShell)));
    await savePreview(
      'mobile-glass-navigation-detail.png',
      await capture(
        region: Rect.fromLTWH(0, viewport.height - 120, viewport.width, 120),
      ),
    );

    if (const bool.fromEnvironment('CAPTURE_LIQUID_GLASS_MOTION')) {
      final frames = Directory('preview/liquid-glass-motion-frames');
      await tester.runAsync(() => frames.create(recursive: true));
      var frame = 0;
      final region = Rect.fromLTWH(
        0,
        viewport.height - 160,
        viewport.width,
        160,
      );
      Future<void> record([int count = 1]) async {
        for (var i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 40));
          final bytes = await capture(region: region);
          await tester.runAsync(
            () => File(
              '${frames.path}/frame_${(frame++).toString().padLeft(3, '0')}.png',
            ).writeAsBytes(bytes),
          );
        }
      }

      Finder tab(int i) => find.bySemanticsLabel(
        tester
            .widget<glass.GlassTabBar>(find.byType(glass.GlassTabBar))
            .tabs[i]
            .semanticLabel!,
      );
      final selection = find.byWidgetPredicate(
        (widget) =>
            widget is glass.AnimatedGlassIndicator &&
            widget.paintBackground &&
            !widget.paintGlass,
      );
      final lens = find.byWidgetPredicate(
        (widget) =>
            widget is glass.AnimatedGlassIndicator &&
            widget.paintGlass &&
            !widget.paintBackground,
      );
      Rect selectionRect() {
        final box = tester.renderObject<RenderBox>(
          find
              .descendant(of: selection, matching: find.byType(Transform))
              .first,
        );
        return MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        );
      }

      await record(6);
      final start = tester.getCenter(tab(0));
      final finish = tester.getCenter(tab(2));
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(const Offset(20, 0));
      await record(16);
      expect(find.byType(RawMagnifier), findsNothing);
      expect(
        tester.widget<glass.AnimatedGlassIndicator>(lens).thickness,
        greaterThan(0),
      );
      for (var step = 1; step <= 16; step++) {
        await gesture.moveTo(Offset.lerp(start, finish, step / 16)!);
        await record();
      }
      await record(4);
      expect(
        selectionRect().center.dx,
        closeTo(tester.getCenter(tab(2)).dx, 3),
      );
      await gesture.up();
      await record(18);
      expect(
        tester
            .widget<glass.GlassTabBar>(find.byType(glass.GlassTabBar))
            .selectedIndex,
        2,
      );
      await tester.tap(tab(1));
      await record(2);
      await tester.tap(tab(3));
      await record(2);
      await tester.tap(tab(0));
      await record(20);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    final dialogContext = tester.element(find.byType(AppShell));
    final result = showDialog<bool>(
      context: dialogContext,
      builder: (context) => AppAlertDialog(
        title: const Text('提示'),
        content: const Text('您确定要强制重启核心吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final dialogMaterial = find
        .descendant(
          of: find.byType(Dialog),
          matching: find.byWidgetPredicate(
            (widget) => widget is Material && widget.shape != null,
          ),
        )
        .first;
    final dialogBounds = tester.getRect(dialogMaterial).inflate(8);
    await savePreview(
      'dialog-mobile-dark.png',
      await capture(region: dialogBounds),
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
    expect(tester.takeException(), isNull);

    state.config.backgroundImage = flatBackground.absolute.path;
    state.refresh();
    await tester.pump();
    await waitForAdmittedWallpaper(tester, flatBackground.absolute.path);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    final flatPreview = await capture();
    expect(
      flatPreview,
      isNot(wallpaperPreview),
      reason: 'The generated wallpaper and flat backdrop must be distinct.',
    );
    await savePreview('mobile-glass-solid.png', flatPreview);
  });

  testWidgets('renders desktop dialog previews in dark and light themes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final font = await tester.runAsync(_loadPreviewFont);
    for (final dark in [true, false]) {
      final captureKey = GlobalKey();
      Future<bool?>? result;
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme:
                (dark
                        ? AppTheme.dark(fontFamily: font ?? '')
                        : AppTheme.light(fontFamily: font ?? ''))
                    .copyWith(platform: TargetPlatform.windows),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () {
                      result = showDialog<bool>(
                        context: context,
                        builder: (dialogContext) => AppAlertDialog(
                          title: const Text('提示'),
                          content: const Text('您确定要强制重启核心吗？'),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, true),
                              child: const Text('确定'),
                            ),
                          ],
                        ),
                      );
                    },
                    child: const Text('Open dialog'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open dialog'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final boundary =
          captureKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = boundary.toImageSync();
      final data = await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.png),
      );
      image.dispose();
      await tester.runAsync(() async {
        final output = Directory('preview');
        await output.create(recursive: true);
        await File.fromUri(
          output.uri.resolve('dialog-desktop-${dark ? 'dark' : 'light'}.png'),
        ).writeAsBytes(
          data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      });
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(await result, isFalse);
      expect(find.byType(AppAlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });
}
