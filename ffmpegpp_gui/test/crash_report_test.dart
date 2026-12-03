import 'dart:io';

import 'package:ffmpegpp_gui/pages/detached_window_page.dart';
import 'package:ffmpegpp_gui/services/crash_report_service.dart';
import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:ffmpegpp_gui/widgets/crash_report_host.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CrashReportService service;
  late Directory directory;

  setUp(() async {
    service = CrashReportService.instance;
    service.dismissAll();
    directory = await Directory.systemTemp.createTemp('crash-report-ui-test-');
    service.directoryForTesting = directory;
  });

  tearDown(() async {
    service.dismissAll();
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  testWidgets('detached builder displays child-channel recovery reports', (
    tester,
  ) async {
    await tester.pumpWidget(
      const DetachedPanelApp(
        args: DetachedWindowArgs(panel: DetachedPanel.elements),
      ),
    );
    service.captureException(
      StateError('channel initialization failed'),
      StackTrace.fromString('channel stack'),
      context: 'detached panel channel/window initialization',
    );
    await tester.pump();
    expect(service.reports.value, isNotEmpty);
    expect(find.text('flutter崩溃啦'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('crash body and log path are clickable and inherit the theme', (
    tester,
  ) async {
    final opened = <String>[];
    final isolated = CrashReportService.createForTesting(
      openPath: (path) async => opened.add(path),
    )..directoryForTesting = directory;
    isolated.captureException(
      'clickable error',
      StackTrace.fromString('full stack'),
    );
    final theme = ThemeData.dark();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: (context, child) => CrashReportHost(
          service: isolated,
          child: child ?? const SizedBox.shrink(),
        ),
        home: const Scaffold(),
      ),
    );
    expect(find.text('flutter崩溃啦'), findsOneWidget);
    expect(find.text('我们遇到了一些问题，所以发生不可避免的错误'), findsOneWidget);
    expect(find.text('以下是崩溃日志路径，您可以点击查看'), findsOneWidget);
    expect(
      Theme.of(tester.element(find.text('flutter崩溃啦'))).colorScheme,
      theme.colorScheme,
    );
    await tester.tap(find.byKey(const ValueKey('crash-report-details')));
    await tester.pumpAndSettle();
    expect(find.text('崩溃报告详情'), findsOneWidget);
    expect(find.byType(SelectableText), findsOneWidget);
    await tester.tap(find.text('返回崩溃页'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('crash-report-log-path')));
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    await tester.pump();
    expect(opened, [isolated.reportPath]);
    expect(find.text(isolated.reportPath), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    isolated.reports.dispose();
  });

  testWidgets('a report raised during build is displayed on the next frame', (
    tester,
  ) async {
    var captured = false;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            CrashReportHost(service: service, child: child!),
        home: Builder(
          builder: (context) {
            if (!captured) {
              captured = true;
              service.captureException('build failure', StackTrace.empty);
            }
            return const Scaffold();
          },
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('flutter崩溃啦'), findsOneWidget);
  });

  testWidgets('crash recovery fits a small detached window', (tester) async {
    tester.view.physicalSize = const Size(280, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    service.captureException('small window error', StackTrace.empty);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            CrashReportHost(service: service, child: child!),
        home: const Scaffold(),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('host shows a report with copy/save/dismiss controls', (
    tester,
  ) async {
    service.captureException(
      Exception('recoverable test error'),
      StackTrace.fromString('test stack'),
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => CrashReportHost(
          service: service,
          child: child ?? const SizedBox.shrink(),
        ),
        home: const Scaffold(body: Text('app content')),
      ),
    );

    expect(find.text('app content'), findsOneWidget);
    expect(find.textContaining('recoverable test error'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('另存为'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.textContaining('recoverable test error'), findsNothing);
  });
}
