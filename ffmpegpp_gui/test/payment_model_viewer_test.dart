import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_strings.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/payment_model/payment_glb.dart';
import 'package:ffmpegpp_gui/widgets/payment_model/payment_model_painter.dart';
import 'package:ffmpegpp_gui/widgets/payment_model_viewer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _PaymentModel extends Fake implements PaymentModel {
  bool disposed = false;

  @override
  bool get isDisposed => disposed;

  @override
  PaymentProjection project({
    required double width,
    required double height,
    required double yaw,
    required double pitch,
    required double zoom,
  }) => PaymentProjection.empty;

  @override
  void dispose() => disposed = true;
}

Future<void> _show(
  WidgetTester tester, {
  required Size size,
  double scale = 1,
  Brightness brightness = Brightness.light,
  String language = 'en',
  PaymentModelLoader? loader,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  debugIsMobilePlatformOverride = false;
  addTearDown(() => debugIsMobilePlatformOverride = null);
  final state = AppState();
  state.config
    ..language = language
    ..cardStyle = 'theme';
  addTearDown(state.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: brightness == Brightness.dark
            ? AppTheme.dark()
            : AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPaymentModelDialog(
                context,
                modelLoader: loader ?? (_, _) async => _PaymentModel(),
              ),
              child: const Text('Sponsor'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Sponsor'));
  await tester.pumpAndSettle();
}

Finder get _close => find.byKey(const ValueKey('payment_dialog_close'));
Finder get _wechat => find.byKey(const ValueKey('payment_wechat'));
Finder get _alipay => find.byKey(const ValueKey('payment_alipay'));
Finder get _toggle => find.byKey(const ValueKey('payment_original_toggle'));
Finder get _scroller => find.byKey(const ValueKey('payment_dialog_scroll'));

void main() {
  testWidgets(
    'short window starts with a static QR and a reachable close action',
    (tester) async {
      await _show(tester, size: const Size(480, 320));
      expect(find.byKey(const ValueKey('rele/wx.png')), findsOneWidget);
      expect(find.byKey(const ValueKey('payment_model_gesture')), findsNothing);
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(_close.hitTestable(), findsOneWidget);
      final closeRect = tester.getRect(_close);
      expect(closeRect.left, greaterThanOrEqualTo(0));
      expect(closeRect.right, lessThanOrEqualTo(480));
      expect(closeRect.bottom, lessThanOrEqualTo(320));
      await tester.ensureVisible(_alipay);
      await tester.pumpAndSettle();
      await tester.tap(_alipay);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rele/zfb.jpg')), findsOneWidget);
      expect(_close.hitTestable(), findsOneWidget);
      await tester.tap(_close);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('payment_model_dialog')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final scenario in [
    (
      size: const Size(320, 480),
      scale: 2.0,
      language: 'en',
      brightness: Brightness.dark,
    ),
    (
      size: const Size(640, 360),
      scale: 1.5,
      language: 'zh',
      brightness: Brightness.light,
    ),
  ]) {
    testWidgets(
      'compact QR drag scrolls the dialog and all actions remain reachable at $scenario',
      (tester) async {
        await _show(
          tester,
          size: scenario.size,
          scale: scenario.scale,
          language: scenario.language,
          brightness: scenario.brightness,
        );
        expect(_close.hitTestable(), findsOneWidget);
        final image = find.byKey(const ValueKey('rele/wx.png'));
        await tester.ensureVisible(image);
        await tester.pumpAndSettle();
        final scrollable = tester.state<ScrollableState>(
          find
              .descendant(of: _scroller, matching: find.byType(Scrollable))
              .first,
        );
        scrollable.position.jumpTo(0);
        await tester.pump();
        await tester.ensureVisible(image);
        await tester.pumpAndSettle();
        final before = scrollable.position.pixels;
        await tester.drag(
          find.byKey(const ValueKey('payment_focus_frame')),
          const Offset(0, 100),
        );
        await tester.pumpAndSettle();
        expect(scrollable.position.pixels, lessThan(before));
        for (final action in [
          _wechat,
          _alipay,
          _toggle,
          find.byKey(const ValueKey('payment_zoom_in')),
          find.byKey(const ValueKey('payment_reset')),
          find.byKey(const ValueKey('payment_zoom_out')),
        ]) {
          await tester.ensureVisible(action);
          await tester.pumpAndSettle();
          expect(action.hitTestable(), findsOneWidget);
        }
        expect(_close.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('wide short dialog aligns the QR and controls side by side', (
    tester,
  ) async {
    await _show(tester, size: const Size(900, 480));
    final viewport = find.byKey(const ValueKey('payment_focus_frame'));
    await tester.ensureVisible(viewport);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(_wechat).left,
      greaterThan(tester.getRect(viewport).right),
    );
    expect(_close.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('large viewport keeps model buttons and explicit QR mode', (
    tester,
  ) async {
    await _show(tester, size: const Size(1200, 900));
    final canvas = find.byKey(const ValueKey('payment_model_canvas'));
    expect(canvas, findsOneWidget);
    await tester.tap(_alipay);
    await tester.pumpAndSettle();
    var painter =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: canvas,
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter!
            as PaymentModelPainter;
    expect(painter.yaw.abs(), closeTo(3.141592653589793, 0.001));
    await tester.tap(find.byKey(const ValueKey('payment_zoom_in')));
    await tester.pump();
    painter =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: canvas,
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter!
            as PaymentModelPainter;
    expect(painter.zoom, greaterThan(1));
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rele/zfb.jpg')), findsOneWidget);
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(canvas, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('compact image buttons zoom and reset without capturing drags', (
    tester,
  ) async {
    await _show(tester, size: const Size(375, 600));
    final image = find.byKey(const ValueKey('payment_original_true'));
    final zoomIn = find.byKey(const ValueKey('payment_zoom_in'));
    final reset = find.byKey(const ValueKey('payment_reset'));
    await tester.ensureVisible(zoomIn);
    await tester.pumpAndSettle();
    await tester.tap(zoomIn);
    await tester.pump();
    expect(
      tester.widget<Transform>(image).transform.getMaxScaleOnAxis(),
      greaterThan(1),
    );
    await tester.tap(reset);
    await tester.pump();
    expect(tester.widget<Transform>(image).transform.getMaxScaleOnAxis(), 1);
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('resizing preserves the selected payment face and loaded model', (
    tester,
  ) async {
    var loads = 0;
    await _show(
      tester,
      size: const Size(1200, 900),
      loader: (_, _) async {
        loads++;
        return _PaymentModel();
      },
    );
    await tester.tap(_alipay);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(375, 480);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rele/zfb.jpg')), findsOneWidget);
    expect(_close.hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(1200, 900);
    await tester.pumpAndSettle();
    final canvas = find.byKey(const ValueKey('payment_model_canvas'));
    expect(canvas, findsOneWidget);
    final painter =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: canvas,
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter!
            as PaymentModelPainter;
    expect(painter.yaw.abs(), closeTo(3.141592653589793, 0.001));
    expect(loads, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'model loading failure still exposes both static payment images',
    (tester) async {
      await _show(
        tester,
        size: const Size(320, 480),
        loader: (_, _) async => throw StateError('model unavailable'),
      );
      expect(
        find.text(AppStrings.en.aboutPaymentModelUnavailable),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('rele/wx.png')), findsOneWidget);
      await tester.ensureVisible(_alipay);
      await tester.pumpAndSettle();
      await tester.tap(_alipay);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rele/zfb.jpg')), findsOneWidget);
      expect(_close.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
