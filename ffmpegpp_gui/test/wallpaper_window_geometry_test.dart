import 'dart:async';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_design_tokens.dart';
import 'package:ffmpegpp_gui/widgets/ai_workflow_card.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:ffmpegpp_gui/widgets/wallpaper_background.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _captureKey = ValueKey('wallpaper-capture');
const _glassKey = ValueKey('wallpaper-glass');
const _viewportSize = Size(360, 480);
const _panelColor = Color(0xff242424);

// Synchronous image delivery keeps the pixel regression independent of file I/O
// and async decoding. Scope and visible background share the exact same pixels.
class _WallpaperProvider extends ImageProvider<_WallpaperProvider> {
  const _WallpaperProvider(this.image);
  final ui.Image image;

  @override
  Future<_WallpaperProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _WallpaperProvider key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    SynchronousFuture(ImageInfo(image: image.clone())),
  );
}

Future<ui.Image> _wallpaper() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const rect = Rect.fromLTWH(0, 0, 360, 480);
  canvas.drawRect(
    rect,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xff00c8dc), Color(0xffd08020)],
      ).createShader(rect),
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(360, 480);
  } finally {
    picture.dispose();
  }
}

class _Pixels {
  _Pixels(this.bytes, this.width, this.scale);
  final ByteData bytes;
  final int width;
  final double scale;

  Color at(Offset point) {
    final x = (point.dx * scale).floor();
    final y = (point.dy * scale).floor();
    final offset = (y * width + x) * 4;
    return Color.fromARGB(
      bytes.getUint8(offset + 3),
      bytes.getUint8(offset),
      bytes.getUint8(offset + 1),
      bytes.getUint8(offset + 2),
    );
  }
}

Future<_Pixels> _capture(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  final scale = tester.view.devicePixelRatio;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: scale);
    try {
      return _Pixels(
        (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!,
        image.width,
        scale,
      );
    } finally {
      image.dispose();
    }
  }))!;
}

void _expectNear(Color actual, Color expected, String reason) {
  final channels = [
    (actual.r - expected.r).abs(),
    (actual.g - expected.g).abs(),
    (actual.b - expected.b).abs(),
    (actual.a - expected.a).abs(),
  ];
  expect(
    channels.every((delta) => delta <= 3 / 255),
    isTrue,
    reason: '$reason: rendered $actual, expected $expected',
  );
}

Widget _host({
  required AppState state,
  required ImageProvider provider,
  required ScrollController controller,
  Size viewport = _viewportSize,
  Offset origin = Offset.zero,
  ValueListenable<Matrix4>? transform,
  bool nestedBoundaries = true,
  bool listBoundaries = true,
  ScrollController? outerController,
  bool workflow = false,
}) {
  Widget card = workflow
      ? const AiWorkflowCard(
          key: _glassKey,
          active: false,
          summary: 'Completed',
          process: SizedBox(height: 100),
          answer: SizedBox(height: 1500),
          style: SurfaceStyle.blur,
        )
      : const AppCard(
          key: _glassKey,
          style: SurfaceStyle.blur,
          surfaceStyle: GlassSurfaceStyle.glass,
          radius: 0,
          child: SizedBox(height: 1600),
        );
  if (nestedBoundaries) {
    card = RepaintBoundary(child: RepaintBoundary(child: card));
  }
  if (transform != null) {
    card = ValueListenableBuilder<Matrix4>(
      valueListenable: transform,
      child: card,
      builder: (_, value, child) => Transform(transform: value, child: child),
    );
  }
  Widget messages = ColoredBox(
    color: _panelColor,
    child: ListView(
      controller: controller,
      addRepaintBoundaries: listBoundaries,
      padding: const EdgeInsets.fromLTRB(32, 20, 32, 0),
      children: [card],
    ),
  );
  if (outerController != null) {
    messages = ListView(
      controller: outerController,
      padding: EdgeInsets.zero,
      children: [
        const SizedBox(height: 40),
        SizedBox(height: viewport.height + 100, child: messages),
        const SizedBox(height: 300),
      ],
    );
  }
  return ChangeNotifierProvider<AppState>.value(
    value: state,
    child: MaterialApp(
      theme: ThemeData.dark(),
      home: Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: EdgeInsets.only(left: origin.dx, top: origin.dy),
          child: RepaintBoundary(
            key: _captureKey,
            child: SizedBox.fromSize(
              size: viewport,
              child: WallpaperWindowScope(
                provider: provider,
                screenSize: viewport,
                overlayColor: Colors.transparent,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image(image: provider, fit: BoxFit.cover),
                    // An opaque message pane makes a missing wallpaper sample
                    // visible, instead of accidentally passing by transparency.
                    messages,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _expectWallpaperAt(
  WidgetTester tester,
  ImageProvider provider,
  Size viewport,
  List<Offset> samples,
) async {
  final rendered = await _capture(tester);
  // Render the same Image widget independently to make BoxFit.cover, fractional
  // DPR, filtering, and aspect-ratio changes part of the pixel oracle.
  final referenceKey = GlobalKey();
  final reference = OverlayEntry(
    builder: (_) => Positioned(
      left: 0,
      top: 0,
      width: viewport.width,
      height: viewport.height,
      child: RepaintBoundary(
        key: referenceKey,
        child: Image(image: provider, fit: BoxFit.cover),
      ),
    ),
  );
  final overlay = tester.state<OverlayState>(find.byType(Overlay).first);
  overlay.insert(reference);
  await tester.pump();
  final boundary =
      referenceKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final expected = (await tester.runAsync(() async {
    final image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    try {
      return _Pixels(
        (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!,
        image.width,
        tester.view.devicePixelRatio,
      );
    } finally {
      image.dispose();
    }
  }))!;
  reference.remove();
  reference.dispose();
  await tester.pump();
  for (final point in samples) {
    _expectNear(
      rendered.at(point),
      expected.at(point),
      'Wallpaper stays at viewport coordinate $point',
    );
  }
}

Future<void> _waitForBlur(
  WidgetTester tester,
  ui.Image source,
  Size viewport,
) async {
  await tester.runAsync(() async {
    final ready = Completer<void>();
    void check() {
      if (!ready.isCompleted &&
          WallpaperBlurCache.currentFor(source, viewport) != null) {
        ready.complete();
      }
    }

    WallpaperBlurCache.image.addListener(check);
    try {
      check();
      await ready.future.timeout(const Duration(seconds: 5));
    } finally {
      WallpaperBlurCache.image.removeListener(check);
    }
  });
  await tester.pump();
  expect(WallpaperBlurCache.currentFor(source, viewport), isNotNull);
}

void main() {
  setUp(() {
    debugIsMobilePlatformOverride = false;
    WallpaperBlurCache.release();
  });
  tearDown(() {
    debugIsMobilePlatformOverride = null;
    WallpaperBlurCache.release();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  for (final dpr in [1.0, 1.25, 3.0]) {
    for (final workflow in [false, true]) {
      testWidgets(
        workflow
            ? 'long AI content stays opaque across repaint layers at DPR $dpr'
            : 'opt-in long glass samples the viewport across repaint layers at DPR $dpr',
        (tester) async {
          tester.view.devicePixelRatio = dpr;
          tester.view.physicalSize = _viewportSize * dpr;
          addTearDown(tester.view.reset);
          final source = (await tester.runAsync(_wallpaper))!;
          addTearDown(source.dispose);
          final provider = _WallpaperProvider(source);
          final state = AppState()
            ..config.cardOpacity = 0
            ..config.glassBlur = 0;
          addTearDown(state.dispose);
          final controller = ScrollController();
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            _host(
              state: state,
              provider: provider,
              controller: controller,
              workflow: workflow,
            ),
          );
          await tester.pump();
          if (workflow) {
            final context = tester.element(find.text('Completed'));
            expect(
              glass.InheritedGlassSurfaceStyle.maybeOf(context),
              glass.GlassSurfaceStyle.solid,
            );
            expect(find.byType(BackdropFilter), findsNothing);
            expect(find.byType(glass.AdaptiveGlass), findsNothing);
          }
          for (final offset in [0.0, 230.0, 610.0, 1050.0]) {
            controller.jumpTo(offset);
            await tester.pump(); // Check the first frame without a repair pump.
            const samples = [
              Offset(130, 130),
              Offset(220, 280),
              Offset(160, 440),
            ];
            if (workflow) {
              final rendered = await _capture(tester);
              for (final point in samples) {
                _expectNear(
                  rendered.at(point),
                  AppDesignTokens.content(Brightness.dark),
                  'Opaque AI content stays readable at $point after scroll $offset',
                );
              }
            } else {
              await _expectWallpaperAt(
                tester,
                provider,
                _viewportSize,
                samples,
              );
            }
          }
          if (workflow) {
            // toImage runs outside the fake clock; the background wallpaper
            // cache can notify once meanwhile. All first-frame pixel assertions
            // above have already passed. Drain that frame, then require idle.
            await tester.pump();
          }
          expect(tester.binding.hasScheduledFrame, isFalse);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
        },
      );
    }
  }

  testWidgets(
    'fallback and cached blur follow an inset viewport through resize',
    (tester) async {
      tester.view.devicePixelRatio = 1.25;
      tester.view.physicalSize = const Size(720, 620) * 1.25;
      addTearDown(tester.view.reset);
      final source = (await tester.runAsync(_wallpaper))!;
      addTearDown(source.dispose);
      final provider = _WallpaperProvider(source);
      final state = AppState()
        ..config.cardOpacity = 0
        ..config.glassBlur = 8;
      addTearDown(state.dispose);
      final controller = ScrollController(initialScrollOffset: 610);
      addTearDown(controller.dispose);
      var viewport = const Size(300, 420);
      Widget host() => _host(
        state: state,
        provider: provider,
        controller: controller,
        viewport: viewport,
        origin: const Offset(47, 35),
        nestedBoundaries: false,
      );
      await tester.pumpWidget(host());
      await _expectWallpaperAt(tester, provider, viewport, const [
        Offset(130, 120),
        Offset(180, 260),
        Offset(150, 360),
      ]);
      await _waitForBlur(tester, source, viewport);
      controller.jumpTo(1000);
      await tester.pump();
      await _expectWallpaperAt(tester, provider, viewport, const [
        Offset(130, 120),
        Offset(180, 260),
        Offset(150, 360),
      ]);

      // A changed aspect ratio must use the source immediately, while the old
      // cached crop is invalid, then switch to the rebuilt crop without moving.
      viewport = const Size(440, 280);
      await tester.pumpWidget(host());
      expect(WallpaperBlurCache.currentFor(source, viewport), isNull);
      await _expectWallpaperAt(tester, provider, viewport, const [
        Offset(130, 80),
        Offset(220, 150),
        Offset(300, 220),
      ]);
      await tester.pump(const Duration(milliseconds: 120));
      await _waitForBlur(tester, source, viewport);
      await _expectWallpaperAt(tester, provider, viewport, const [
        Offset(130, 80),
        Offset(220, 150),
        Offset(300, 220),
      ]);

      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(720, 620) * 3;
      await tester.pump();
      await _expectWallpaperAt(tester, provider, viewport, const [
        Offset(130, 80),
        Offset(220, 150),
        Offset(300, 220),
      ]);
      await tester.pumpWidget(const SizedBox());
      // Routes share this bounded cache entry after their listeners detach.
      // Evict it before checking that only the test-owned source handle remains.
      await provider.evict();
      await tester.pump();
      expect(source.debugGetOpenHandleStackTraces(), hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('nested scrolls update retained glass layers in the same frame', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = _viewportSize;
    addTearDown(tester.view.reset);
    final source = (await tester.runAsync(_wallpaper))!;
    addTearDown(source.dispose);
    final provider = _WallpaperProvider(source);
    final state = AppState()
      ..config.cardOpacity = 0
      ..config.glassBlur = 0;
    addTearDown(state.dispose);
    final inner = ScrollController();
    final outer = ScrollController();
    addTearDown(inner.dispose);
    addTearDown(outer.dispose);
    await tester.pumpWidget(
      _host(
        state: state,
        provider: provider,
        controller: inner,
        outerController: outer,
      ),
    );
    for (final offsets in [
      (0.0, 0.0),
      (610.0, 0.0),
      (610.0, 160.0),
      (820.0, 80.0),
    ]) {
      inner.jumpTo(offsets.$1);
      outer.jumpTo(offsets.$2);
      await tester.pump();
      await _expectWallpaperAt(tester, provider, _viewportSize, const [
        Offset(130, 130),
        Offset(220, 280),
        Offset(160, 400),
      ]);
    }
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets(
    'ancestor transforms update without repainting the retained card',
    (tester) async {
      tester.view.devicePixelRatio = 1.25;
      tester.view.physicalSize = _viewportSize * 1.25;
      addTearDown(tester.view.reset);
      final source = (await tester.runAsync(_wallpaper))!;
      addTearDown(source.dispose);
      final provider = _WallpaperProvider(source);
      final state = AppState()
        ..config.cardOpacity = 0
        ..config.glassBlur = 0;
      addTearDown(state.dispose);
      final controller = ScrollController(initialScrollOffset: 610);
      addTearDown(controller.dispose);
      final transform = ValueNotifier(Matrix4.identity());
      addTearDown(transform.dispose);
      await tester.pumpWidget(
        _host(
          state: state,
          provider: provider,
          controller: controller,
          transform: transform,
        ),
      );
      for (final matrix in [
        Matrix4.identity(),
        Matrix4.identity()..rotateZ(0.025),
        Matrix4.identity()..scaleByDouble(0.9, 1.1, 1, 1),
        Matrix4.identity()..setEntry(0, 1, 0.035),
      ]) {
        transform.value = matrix;
        await tester.pump();
        await _expectWallpaperAt(tester, provider, _viewportSize, const [
          Offset(130, 130),
          Offset(220, 280),
          Offset(160, 400),
        ]);
      }
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
