import 'dart:async';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/theme/app_page_transitions.dart';
import 'package:ffmpegpp_gui/widgets/window_chrome.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _captureKey = ValueKey('window-frame-capture');

Future<List<int>> _expectTransparentCorners(WidgetTester tester) async {
  final corners = <int>[];
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    try {
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      for (final (x, y) in [
        (0, 0),
        (image.width - 1, 0),
        (0, image.height - 1),
        (image.width - 1, image.height - 1),
      ]) {
        expect(bytes.getUint8((y * image.width + x) * 4 + 3), 0);
      }
      final radius = (kLinuxWindowCornerRadius * tester.view.devicePixelRatio)
          .ceil();
      for (final (left, top) in [
        (0, 0),
        (image.width - radius, 0),
        (0, image.height - radius),
        (image.width - radius, image.height - radius),
      ]) {
        for (var y = top; y < top + radius; y++) {
          for (var x = left; x < left + radius; x++) {
            corners.add(bytes.getUint8((y * image.width + x) * 4 + 3));
          }
        }
      }
      final center = ((image.height ~/ 2) * image.width + image.width ~/ 2) * 4;
      expect(bytes.getUint8(center + 3), 255);
    } finally {
      image.dispose();
    }
  });
  return corners;
}

// Multiple opaque route surfaces and backdrop layers reproduce the extra edge
// coverage from a new page overlapping the outgoing page. A repaint boundary
// also exercises retained route layers; the window mask must not depend on them.
Widget _page(Color color) => RepaintBoundary(
  child: Stack(
    fit: StackFit.expand,
    children: [
      ColoredBox(color: color),
      BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: const ColoredBox(color: Color(0x20ffffff)),
      ),
    ],
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), (
          call,
        ) async {
          if (call.method == 'isMaximized') return false;
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('keeps transparent corners during push and pop at DPR $scale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = scale;
      tester.view.physicalSize = Size(200 * scale, 160 * scale);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          builder: (_, child) => RepaintBoundary(
            key: _captureKey,
            child: LinuxWindowFrame(
              child: ColoredBox(color: Colors.white, child: child!),
            ),
          ),
          home: _page(Colors.blue),
        ),
      );
      await tester.pumpAndSettle();
      final initialMask = await _expectTransparentCorners(tester);
      navigator.currentState!.push<void>(
        AppPageRoute(builder: (_) => _page(Colors.orange)),
      );
      await tester.pump();
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(await _expectTransparentCorners(tester), initialMask);
      }
      navigator.currentState!.pop();
      await tester.pump();
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(await _expectTransparentCorners(tester), initialMask);
      }
      await tester.pumpAndSettle();
    }, skip: !isLinuxPlatform);
  }

  for (final latestMaximized in [true, false]) {
    testWidgets(
      'newer window event wins over initial query (maximized: $latestMaximized)',
      (tester) async {
        final response = Completer<bool>();
        var pendingQueries = 0;
        var deliveredReplies = 0;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async {
            if (call.method != 'isMaximized') return null;
            pendingQueries++;
            final value = await response.future;
            deliveredReplies++;
            return value;
          },
        );
        await tester.pumpWidget(
          const MaterialApp(
            home: LinuxWindowFrame(
              child: Column(
                children: [
                  WindowChromeBar(),
                  Expanded(child: SizedBox.expand()),
                ],
              ),
            ),
          ),
        );
        expect(pendingQueries, 2);
        expect(deliveredReplies, 0);
        ClipRRect frameClip() => tester.widget<ClipRRect>(
          find
              .descendant(
                of: find.byType(LinuxWindowFrame),
                matching: find.byType(ClipRRect),
              )
              .first,
        );
        void expectLatestState() {
          expect(
            frameClip().borderRadius,
            BorderRadius.circular(
              latestMaximized ? 0 : kLinuxWindowCornerRadius,
            ),
          );
          expect(
            find.byIcon(
              latestMaximized ? Icons.filter_none : Icons.crop_square,
            ),
            findsOneWidget,
          );
        }

        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'window_manager',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('onEvent', {
              'eventName': latestMaximized ? 'maximize' : 'unmaximize',
            }),
          ),
          (_) {},
        );
        await tester.pump();
        expectLatestState();
        expect(deliveredReplies, 0);
        response.complete(!latestMaximized);
        // Drain the MethodChannel reply chain and paint the state it produced.
        // One pump can assert too early, before the stale reply is applied.
        await tester.pumpAndSettle();
        expect(deliveredReplies, 2);
        expectLatestState();
        if (latestMaximized) {
          expect(frameClip().clipBehavior, isNot(Clip.antiAliasWithSaveLayer));
        }
      },
      skip: !isLinuxPlatform,
    );
  }

  testWidgets('clips window content with Linux corner radius', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LinuxWindowFrame(
          child: ColoredBox(color: Colors.blue, child: SizedBox.expand()),
        ),
      ),
    );

    final clips = tester.widgetList<ClipRRect>(find.byType(ClipRRect));
    if (isLinuxPlatform) {
      expect(
        clips.any(
          (clip) =>
              clip.borderRadius ==
              BorderRadius.circular(kLinuxWindowCornerRadius),
        ),
        isTrue,
      );
    } else {
      expect(clips, isEmpty);
    }
  });
}
