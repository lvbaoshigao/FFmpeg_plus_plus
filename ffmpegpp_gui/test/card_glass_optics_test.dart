import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:ffmpegpp_gui/widgets/wallpaper_background.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _captureKey = ValueKey('glass-optics');
const _size = Size(320, 220);

class _AppearanceState extends AppState {
  final settings = AppConfig(cardOpacity: 1);
  @override
  AppConfig get config => settings;
  void refresh() => notifyListeners();
}

class _DecodedWallpaper extends ImageProvider<_DecodedWallpaper> {
  const _DecodedWallpaper(this.image);
  final ui.Image image;

  @override
  Future<_DecodedWallpaper> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _DecodedWallpaper key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    SynchronousFuture(ImageInfo(image: image.clone())),
  );

  @override
  bool operator ==(Object other) =>
      other is _DecodedWallpaper && other.image == image;
  @override
  int get hashCode => image.hashCode;
}

class _Stripes extends CustomPainter {
  const _Stripes();

  @override
  void paint(Canvas canvas, Size size) {
    for (var x = 0.0; x < size.width; x += 16) {
      canvas.drawRect(
        Rect.fromLTWH(x, 0, 16, size.height),
        Paint()
          ..color = (x ~/ 16).isEven
              ? const Color(0xFF484848)
              : const Color(0xFFB8B8B8),
      );
    }
  }

  @override
  bool shouldRepaint(_Stripes oldDelegate) => false;
}

Future<void> _pumpCard(
  WidgetTester tester,
  _AppearanceState state, {
  required Brightness brightness,
  bool stripes = false,
  bool floating = false,
  ui.Image? wallpaper,
  bool highContrast = false,
  bool reduceTransparency = false,
  Color backdrop = const Color(0xFF787878),
}) async {
  state.refresh();
  final surface = ColoredBox(
    color: backdrop,
    child: CustomPaint(
      painter: stripes ? const _Stripes() : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: floating
            ? const MobileGlassPill(
                padding: EdgeInsets.zero,
                child: SizedBox.expand(),
              )
            : const AppCard(style: 'theme', child: SizedBox.expand()),
      ),
    ),
  );
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        themeAnimationDuration: Duration.zero,
        theme: brightness == Brightness.dark
            ? AppTheme.dark(seedColor: state.config.themeColor)
            : AppTheme.light(seedColor: state.config.themeColor),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(highContrast: highContrast, disableAnimations: true),
          child: AppGlassTheme(
            child: glass.GlassAccessibilityScope(
              reduceTransparency: reduceTransparency,
              child: child!,
            ),
          ),
        ),
        home: RepaintBoundary(
          key: _captureKey,
          child: wallpaper == null
              ? surface
              : WallpaperWindowScope(
                  provider: _DecodedWallpaper(wallpaper),
                  screenSize: _size,
                  overlayColor: Colors.transparent,
                  child: surface,
                ),
        ),
      ),
    ),
  );
  await tester.pump();
  expect(tester.takeException(), isNull);
}

Future<ByteData> _pixels(WidgetTester tester, String name) async {
  return (await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_captureKey),
    );
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      if (const bool.fromEnvironment('GLASS_QA_CAPTURE')) {
        const phase = String.fromEnvironment(
          'GLASS_QA_PHASE',
          defaultValue: 'after',
        );
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('docs/verification/glass-optics/$phase/$name.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(png!.buffer.asUint8List());
      }
      return (await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      ))!;
    } finally {
      image.dispose();
    }
  }))!;
}

List<int> _centerPixel(ByteData rgba) {
  final offset = (110 * _size.width.toInt() + 160) * 4;
  return List.generate(4, (channel) => rgba.getUint8(offset + channel));
}

// Background detail retained in a text-free band, measured from rendered pixels.
double _detailContrast(ByteData rgba) {
  final values = <double>[];
  for (var x = 80; x < 240; x++) {
    final offset = (110 * _size.width.toInt() + x) * 4;
    values.add(
      (rgba.getUint8(offset) +
              rgba.getUint8(offset + 1) +
              rgba.getUint8(offset + 2)) /
          3,
    );
  }
  final mean = values.reduce((a, b) => a + b) / values.length;
  return math.sqrt(
    values.map((value) => math.pow(value - mean, 2)).reduce((a, b) => a + b) /
        values.length,
  );
}

void main() {
  tearDown(() {
    debugIsMobilePlatformOverride = null;
    resetDesktopGlassForTesting();
    WallpaperBlurCache.release();
    WallpaperBlurCache.rasterizeForTesting = null;
  });

  for (final mobile in [false, true]) {
    for (final brightness in Brightness.values) {
      final label = '${mobile ? 'mobile' : 'desktop'}-${brightness.name}';
      testWidgets('glass tint stays neutral across accent changes: $label', (
        tester,
      ) async {
        debugIsMobilePlatformOverride = mobile;
        tester.view
          ..physicalSize = _size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final state = _AppearanceState();
        addTearDown(state.dispose);
        for (final material in [
          CardMaterial.frosted,
          CardMaterial.liquidGlass,
        ]) {
          state.config.cardMaterial = material;
          state.config.themeColor = 0xFF2563EB;
          state.config.themeColor2 = -1;
          await _pumpCard(tester, state, brightness: brightness);
          final blue = _centerPixel(
            await _pixels(tester, '$label-${material.name}-blue'),
          );
          state.config.themeColor = 0xFFDC2626;
          state.config.themeColor2 = 0xFFF59E0B;
          await _pumpCard(tester, state, brightness: brightness);
          final red = _centerPixel(
            await _pixels(tester, '$label-${material.name}-red'),
          );
          expect(
            red,
            blue,
            reason:
                'A neutral backdrop must not acquire the theme accent under ${material.name}.',
          );
        }
        // Control: explicit theme-colored solid cards still use the accent.
        state.config.cardMaterial = CardMaterial.solid;
        await _pumpCard(tester, state, brightness: brightness);
        final redSolid = _centerPixel(
          await _pixels(tester, '$label-solid-red'),
        );
        state.config.themeColor = 0xFF2563EB;
        state.config.themeColor2 = -1;
        await _pumpCard(tester, state, brightness: brightness);
        expect(
          _centerPixel(await _pixels(tester, '$label-solid-blue')),
          isNot(redSolid),
        );
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets(
        'floating glass is neutral across presets and accents: $label',
        (tester) async {
          debugIsMobilePlatformOverride = mobile;
          tester.view
            ..physicalSize = _size
            ..devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final state = _AppearanceState();
          addTearDown(state.dispose);
          for (final material in [
            CardMaterial.frosted,
            CardMaterial.liquidGlass,
            CardMaterial.transparentLiquidGlass,
          ]) {
            state.config.cardMaterial = material;
            state.config.glassFollowTheme = true;
            state.config.themeColor = 0xFF2563EB;
            await _pumpCard(
              tester,
              state,
              brightness: brightness,
              floating: true,
            );
            final blue = _centerPixel(
              await _pixels(tester, '$label-pill-${material.name}-blue'),
            );
            // A navigation preset must not rewrite the independent card material.
            state.config.themePreset = AppThemePreset.frosted;
            state.config.themeColor = 0xFFDC2626;
            await _pumpCard(
              tester,
              state,
              brightness: brightness,
              floating: true,
            );
            expect(
              _centerPixel(
                await _pixels(tester, '$label-pill-${material.name}-red'),
              ),
              blue,
            );
          }
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );

      testWidgets('gloss retains more background detail than frost: $label', (
        tester,
      ) async {
        debugIsMobilePlatformOverride = mobile;
        tester.view
          ..physicalSize = _size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final state = _AppearanceState();
        addTearDown(state.dispose);
        final recorder = ui.PictureRecorder();
        const _Stripes().paint(Canvas(recorder), _size);
        final picture = recorder.endRecording();
        final wallpaper = (await tester.runAsync(
          () => picture.toImage(320, 220),
        ))!;
        picture.dispose();
        addTearDown(wallpaper.dispose);
        Future<ui.Image>? raster;
        WallpaperBlurCache.rasterizeForTesting = (picture, width, height) =>
            raster = picture.toImage(width, height);
        Future<void> settleWallpaper() async {
          // Advance the documented 120ms cache debounce, then await its real raster.
          await tester.pump(const Duration(milliseconds: 120));
          if (raster != null) await tester.runAsync(() => raster!);
          await tester.pump();
          final window = WallpaperWindowScope.maybeOf(
            tester.element(find.byType(AppCard)),
          )!.value!;
          expect(
            window.blurred,
            isNotNull,
            reason: 'Exercise the published shared blur, not just the pending-source fallback.',
          );
        }

        for (final mode in ['live', 'wallpaper', 'floating']) {
          final image = mode == 'wallpaper' ? wallpaper : null;
          state.config.cardMaterial = CardMaterial.frosted;
          await _pumpCard(
            tester,
            state,
            brightness: brightness,
            stripes: true,
            wallpaper: image,
            floating: mode == 'floating',
          );
          if (image != null) await settleWallpaper();
          final frost = _detailContrast(
            await _pixels(tester, '$label-$mode-frosted-detail'),
          );
          state.config.cardMaterial = CardMaterial.liquidGlass;
          await _pumpCard(
            tester,
            state,
            brightness: brightness,
            stripes: true,
            wallpaper: image,
            floating: mode == 'floating',
          );
          if (image != null) await settleWallpaper();
          final gloss = _detailContrast(
            await _pixels(tester, '$label-$mode-gloss-detail'),
          );
          expect(
            gloss,
            greaterThan(frost * 2.5),
            reason:
                '$mode gloss must visibly preserve detail that matte frost diffuses.',
          );
          if (image != null) {
            final window = WallpaperWindowScope.maybeOf(
              tester.element(find.byType(AppCard)),
            )!.value!;
            expect(
              window.blurSigma,
              4,
              reason: 'The wallpaper cache must follow the new material sigma.',
            );
          }
          state.config.cardMaterial = CardMaterial.transparentLiquidGlass;
          await _pumpCard(
            tester,
            state,
            brightness: brightness,
            stripes: true,
            floating: mode == 'floating',
          );
          final clear = _detailContrast(
            await _pixels(tester, '$label-$mode-clear-detail'),
          );
          expect(
            clear,
            greaterThan(gloss * 1.2),
            reason: 'Clear glass must preserve more detail than regular gloss.',
          );
          await tester.pumpWidget(const SizedBox.shrink());
          WallpaperBlurCache.release();
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets('desktop shader preserves the gloss and frost distinction', (
    tester,
  ) async {
    debugIsMobilePlatformOverride = false;
    tester.view
      ..physicalSize = _size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    expect(await initializeDesktopGlass(), isTrue);
    final state = _AppearanceState();
    addTearDown(state.dispose);
    for (final brightness in Brightness.values) {
      state.config.cardMaterial = CardMaterial.frosted;
      await _pumpCard(tester, state, brightness: brightness, stripes: true);
      final frost = _detailContrast(
        await _pixels(tester, 'shader-${brightness.name}-frost'),
      );
      state.config.cardMaterial = CardMaterial.liquidGlass;
      await _pumpCard(tester, state, brightness: brightness, stripes: true);
      final gloss = _detailContrast(
        await _pixels(tester, 'shader-${brightness.name}-gloss'),
      );
      expect(gloss, greaterThan(frost * 2.5));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'glass transmits backdrop colors and honors opaque accessibility',
    (tester) async {
      tester.view
        ..physicalSize = _size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = _AppearanceState();
      addTearDown(state.dispose);
      for (final material in CardMaterial.values.where(
        (material) => material != CardMaterial.solid,
      )) {
        state.config.cardMaterial = material;
        await _pumpCard(
          tester,
          state,
          brightness: Brightness.dark,
          backdrop: Colors.red,
        );
        final red = _centerPixel(await _pixels(tester, 'backdrop-red'));
        await _pumpCard(
          tester,
          state,
          brightness: Brightness.dark,
          backdrop: Colors.blue,
        );
        final blue = _centerPixel(await _pixels(tester, 'backdrop-blue'));
        expect(red[0], greaterThan(red[2]));
        expect(blue[2], greaterThan(blue[0]));
        for (final highContrast in [false, true]) {
          await _pumpCard(
            tester,
            state,
            brightness: Brightness.dark,
            highContrast: highContrast,
            reduceTransparency: !highContrast,
          );
          expect(find.byType(BackdropFilter), findsNothing);
          final accessibleRed = _centerPixel(
            await _pixels(tester, 'accessible-red'),
          );
          await _pumpCard(
            tester,
            state,
            brightness: Brightness.dark,
            highContrast: highContrast,
            reduceTransparency: !highContrast,
            backdrop: Colors.blue,
          );
          expect(
            _centerPixel(await _pixels(tester, 'accessible-blue')),
            accessibleRed,
          );
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
