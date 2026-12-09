import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/services/android_platform.dart';
import 'package:ffmpegpp_gui/widgets/fluid_cloud_diagnostics.dart';
import 'package:ffmpegpp_gui/widgets/progress_notification_preview.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('ffmpegpp/android');

Widget _harness(
  Widget child, {
  Brightness brightness = Brightness.light,
  double scale = 1,
}) => MaterialApp(
  theme: ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: Colors.blue,
      brightness: brightness,
    ),
  ),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: child,
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, Object?> status;
  late Map<String, Object?> result;
  late List<MethodCall> calls;
  late bool stopAccepted;

  setUp(() {
    debugIsAndroidPlatformOverride = true;
    status = {
      'colorOs': true,
      'colorOsVersion': '15',
      'debugBuild': true,
      'integrationConfigured': false,
      'integrationAvailable': true,
      'usingDemoTemplate': true,
      'testModeAvailable': true,
      'intentShareAvailable': true,
      'liveUpdatesSupported': false,
      'promotedNotificationsAllowed': false,
      'progressChannelEnabled': true,
      'progressDelivery': 'fluidcloud',
    };
    result = {
      'accepted': true,
      'delivery': 'fluidcloud',
      'usingDemoTemplate': true,
      'durationSeconds': 20,
    };
    calls = [];
    stopAccepted = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'fluidCloudStatus':
              return status;
            case 'testFluidCloud':
              return result;
            case 'stopFluidCloudTest':
              return stopAccepted;
            case 'fluidCloudProgress':
            case 'openLiveUpdateSettings':
              return true;
            default:
              throw PlatformException(code: 'unexpected_method');
          }
        });
  });

  tearDown(() {
    debugIsAndroidPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  FluidCloudDiagnostics diagnostics({bool isZh = true}) =>
      FluidCloudDiagnostics(isZh: isZh, value: false, onChanged: (_) {});

  testWidgets('debug sample can be enabled without production identifiers', (
    tester,
  ) async {
    bool? enabled;
    await tester.pumpWidget(
      _harness(
        FluidCloudDiagnostics(
          isZh: true,
          value: false,
          onChanged: (value) => enabled = value,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final control = find.byKey(const ValueKey('fluid-cloud-progress-switch'));
    expect(tester.widget<Switch>(control).onChanged, isNotNull);
    expect(find.textContaining('调试样例模式'), findsOneWidget);
    expect(find.textContaining('智慧建议服务'), findsOneWidget);
    await tester.tap(control);
    expect(enabled, isTrue);
  });

  testWidgets('unreachable provider stays visible with disabled reason', (
    tester,
  ) async {
    status['intentShareAvailable'] = false;
    await tester.pumpWidget(_harness(diagnostics()));
    await tester.pumpAndSettle();
    expect(find.text('OPPO 流体云'), findsOneWidget);
    final control = find.byKey(const ValueKey('fluid-cloud-progress-switch'));
    expect(tester.widget<Switch>(control).onChanged, isNull);
    expect(find.textContaining('provider_unavailable'), findsWidgets);
  });

  testWidgets('unconfigured release explains platform authorization', (
    tester,
  ) async {
    status.addAll({
      'debugBuild': false,
      'integrationAvailable': false,
      'usingDemoTemplate': false,
      'testModeAvailable': false,
    });
    await tester.pumpWidget(_harness(diagnostics()));
    await tester.pumpAndSettle();
    expect(find.textContaining('integration_unconfigured'), findsWidgets);
    expect(find.textContaining('正式接入需 OPPO 平台授权'), findsOneWidget);
  });

  testWidgets('release can use standard Live Update without OPPO identifiers', (
    tester,
  ) async {
    status.addAll({
      'debugBuild': false,
      'integrationAvailable': false,
      'usingDemoTemplate': false,
      'testModeAvailable': false,
      'intentShareAvailable': false,
      'liveUpdatesSupported': true,
    });
    await tester.pumpWidget(_harness(diagnostics()));
    await tester.pumpAndSettle();
    final control = find.byKey(const ValueKey('fluid-cloud-progress-switch'));
    expect(tester.widget<Switch>(control).onChanged, isNotNull);
    expect(find.textContaining('可使用 Android 标准 Live Update'), findsOneWidget);
    expect(find.textContaining('integration_unconfigured'), findsNothing);
    expect(
      find.byKey(const ValueKey('fluid-cloud-live-update-settings')),
      findsOneWidget,
    );
  });

  testWidgets('ColorOS 14 icon guidance is for the developer', (tester) async {
    status['colorOsVersion'] = 'V14.0';
    status['legacyIconConfigured'] = false;
    await tester.pumpWidget(_harness(diagnostics()));
    await tester.pumpAndSettle();
    expect(find.textContaining('oppoFluidCloudLegacyIconUrl'), findsOneWidget);
    expect(find.textContaining('HTTPS'), findsOneWidget);
  });

  testWidgets('rejected test retains exact code and raw error, never success', (
    tester,
  ) async {
    result = {
      'accepted': false,
      'delivery': 'unavailable',
      'code': '10101001',
      'message': 'Permission denied by IntelligentIntent',
      'usingDemoTemplate': true,
      'durationSeconds': 20,
    };
    await tester.pumpWidget(_harness(diagnostics()));
    await tester.pumpAndSettle();
    final testButton = find.byKey(const ValueKey('fluid-cloud-test'));
    await tester.ensureVisible(testButton);
    await tester.tap(testButton);
    await tester.pumpAndSettle();
    expect(find.textContaining('测试未被系统接收'), findsOneWidget);
    expect(find.textContaining('10101001'), findsWidgets);
    expect(find.textContaining('已提交系统'), findsNothing);
    final details = find.byKey(const ValueKey('fluid-cloud-details'));
    await tester.ensureVisible(details);
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText &&
            (widget.data ?? '').contains(
              'Permission denied by IntelligentIntent',
            ),
      ),
      findsOneWidget,
    );
    expect(
      calls.map((call) => call.method),
      isNot(contains('testNotification')),
    );
    expect(
      calls.map((call) => call.method),
      isNot(contains('fluidCloudProgress')),
    );
  });

  testWidgets('accepted live update is a submission and can be stopped', (
    tester,
  ) async {
    status['intentShareAvailable'] = false;
    status['liveUpdatesSupported'] = true;
    result['delivery'] = 'live_update';
    await tester.pumpWidget(_harness(diagnostics()));
    await tester.pumpAndSettle();
    final testButton = find.byKey(const ValueKey('fluid-cloud-test'));
    await tester.ensureVisible(testButton);
    await tester.tap(testButton);
    await tester.pumpAndSettle();
    expect(find.textContaining('已提交系统'), findsOneWidget);
    expect(find.textContaining('不代表已展示'), findsWidgets);
    expect(find.textContaining('Live Update'), findsWidgets);
    final stop = find.byKey(const ValueKey('fluid-cloud-stop-test'));
    await tester.ensureVisible(stop);
    await tester.tap(stop);
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'stopFluidCloudTest'),
      hasLength(1),
    );
    expect(find.textContaining('测试已停止'), findsOneWidget);
    final settings = find.byKey(
      const ValueKey('fluid-cloud-live-update-settings'),
    );
    await tester.ensureVisible(settings);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'openLiveUpdateSettings'),
      hasLength(1),
    );
  });

  testWidgets('failed stop stays visible and allows retry', (tester) async {
    stopAccepted = false;
    await tester.pumpWidget(_harness(diagnostics()));
    await tester.pumpAndSettle();
    final testButton = find.byKey(const ValueKey('fluid-cloud-test'));
    await tester.ensureVisible(testButton);
    await tester.tap(testButton);
    await tester.pumpAndSettle();
    final stop = find.byKey(const ValueKey('fluid-cloud-stop-test'));
    await tester.ensureVisible(stop);
    await tester.tap(stop);
    await tester.pumpAndSettle();
    expect(find.textContaining('停止测试失败'), findsOneWidget);
    expect(find.textContaining('stop_failed'), findsOneWidget);
    expect(find.textContaining('测试已停止'), findsNothing);
    expect(tester.widget<TextButton>(stop).onPressed, isNotNull);
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(stop).onPressed, isNotNull);
    expect(tester.widget<TextButton>(testButton).onPressed, isNull);
    expect(find.textContaining('停止测试失败'), findsOneWidget);
    stopAccepted = true;
    await tester.ensureVisible(stop);
    await tester.tap(stop);
    await tester.pumpAndSettle();
    expect(find.textContaining('测试已停止'), findsOneWidget);
    expect(find.textContaining('停止测试失败'), findsNothing);
    expect(
      calls.where((call) => call.method == 'stopFluidCloudTest'),
      hasLength(2),
    );
  });

  testWidgets('live update promotion permission has a separate explanation', (
    tester,
  ) async {
    status['liveUpdatesSupported'] = true;
    result.addAll({
      'accepted': false,
      'delivery': 'unavailable',
      'code': 'promotion_disabled',
      'message': 'Promoted notifications are disabled',
    });
    await tester.pumpWidget(_harness(diagnostics()));
    await tester.pumpAndSettle();
    final testButton = find.byKey(const ValueKey('fluid-cloud-test'));
    await tester.ensureVisible(testButton);
    await tester.tap(testButton);
    await tester.pumpAndSettle();
    expect(find.textContaining('promotion_disabled'), findsOneWidget);
    expect(find.textContaining('普通通知权限不能替代此开关'), findsOneWidget);
    expect(find.textContaining('已提交系统'), findsNothing);
  });

  testWidgets('minimized progress channel differs from a blocked channel', (
    tester,
  ) async {
    status['liveUpdatesSupported'] = true;
    status['progressChannelEnabled'] = true;
    status['progressChannelPromotable'] = false;
    await tester.pumpWidget(_harness(diagnostics()));
    await tester.pumpAndSettle();
    expect(find.textContaining('progress_channel_minimized'), findsOneWidget);
    expect(find.textContaining('取消最小化'), findsOneWidget);
    expect(find.textContaining('渠道已关闭'), findsNothing);
  });

  testWidgets('an unavailable route is never reported as an accepted test', (
    tester,
  ) async {
    result['accepted'] = true;
    result['delivery'] = 'unavailable';
    await tester.pumpWidget(_harness(diagnostics()));
    await tester.pumpAndSettle();
    final testButton = find.byKey(const ValueKey('fluid-cloud-test'));
    await tester.ensureVisible(testButton);
    await tester.tap(testButton);
    await tester.pumpAndSettle();
    expect(find.textContaining('测试未被系统接收'), findsOneWidget);
    expect(find.textContaining('已提交系统'), findsNothing);
    expect(find.byKey(const ValueKey('fluid-cloud-stop-test')), findsNothing);
  });

  testWidgets('refresh and resume recheck status without losing last error', (
    tester,
  ) async {
    status['lastErrorCode'] = '10103003';
    status['lastErrorMessage'] = 'System switch off';
    await tester.pumpWidget(_harness(diagnostics()));
    await tester.pumpAndSettle();
    expect(find.textContaining('10103003'), findsOneWidget);
    status['intentShareAvailable'] = false;
    final refresh = find.byKey(const ValueKey('fluid-cloud-refresh'));
    await tester.ensureVisible(refresh);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Switch>(
            find.byKey(const ValueKey('fluid-cloud-progress-switch')),
          )
          .onChanged,
      isNull,
    );
    status['intentShareAvailable'] = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Switch>(
            find.byKey(const ValueKey('fluid-cloud-progress-switch')),
          )
          .onChanged,
      isNotNull,
    );
    expect(find.textContaining('10103003'), findsOneWidget);
    expect(calls.where((call) => call.method == 'fluidCloudStatus').length, 3);
  });

  test(
    'platform exceptions retain failure details in the test result',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            throw PlatformException(
              code: '10103003',
              message: 'System switch off',
            );
          });
      final response = await AndroidPlatformBridge.testFluidCloud();
      expect(response?['accepted'], isFalse);
      expect(response?['code'], '10103003');
      expect(response?['message'], 'System switch off');
    },
  );

  test(
    'structured progress fields reach native without starting a test',
    () async {
      await AndroidPlatformBridge.fluidCloudProgress(
        filename: 'demo.mp4',
        progress: 42,
        taskId: 'task-1',
        scene: 'transcode',
        title: 'Transcoding',
        primaryText: 'demo.mp4',
        secondaryText: '2.1x · 00:48',
        indeterminate: false,
        speed: '2.1x',
        remaining: '00:48',
        queueCount: 2,
      );
      expect(calls.single.method, 'fluidCloudProgress');
      expect(calls.single.arguments, {
        'filename': 'demo.mp4',
        'progress': 42,
        'taskId': 'task-1',
        'scene': 'transcode',
        'title': 'Transcoding',
        'primaryText': 'demo.mp4',
        'secondaryText': '2.1x · 00:48',
        'indeterminate': false,
        'speed': '2.1x',
        'remaining': '00:48',
        'queueCount': 2,
      });
    },
  );

  for (final size in [
    const Size(320, 640),
    const Size(375, 812),
    const Size(812, 375),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'diagnostics and preview reflow at $size $brightness 2x text',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            _harness(
              diagnostics(isZh: false),
              brightness: brightness,
              scale: 2,
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(ProgressNotificationPreview), findsNothing);
          final details = find.byKey(const ValueKey('fluid-cloud-details'));
          await tester.ensureVisible(details);
          await tester.tap(details);
          await tester.pumpAndSettle();
          final preview = find.byKey(const ValueKey('fluid-cloud-preview'));
          await tester.ensureVisible(preview);
          await tester.tap(preview);
          await tester.pumpAndSettle();
          expect(find.text('42%'), findsOneWidget);
          expect(find.textContaining('Illustration'), findsWidgets);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
