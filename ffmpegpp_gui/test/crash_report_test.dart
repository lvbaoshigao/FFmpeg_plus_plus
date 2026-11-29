import 'dart:io';

import 'package:ffmpegpp_gui/pages/detached_window_page.dart';
import 'package:ffmpegpp_gui/services/crash_report_service.dart';
import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:ffmpegpp_gui/widgets/crash_report_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
    expect(find.text('FFmpeg++ recovered from an error'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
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
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Dismiss'), findsOneWidget);

    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.textContaining('recoverable test error'), findsNothing);
  });
}
