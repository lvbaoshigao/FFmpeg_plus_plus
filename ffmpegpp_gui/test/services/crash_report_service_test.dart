import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:ffmpegpp_gui/services/crash_report_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CrashReportService service;
  late Directory directory;

  setUp(() async {
    service = CrashReportService.instance;
    service.dismissAll();
    directory = await Directory.systemTemp.createTemp('crash-report-test-');
    service.directoryForTesting = directory;
    service.diagnosticAttachmentProvider = null;
  });

  tearDown(() async {
    service.dismissAll();
    service.diagnosticAttachmentProvider = null;
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('global Flutter and platform handlers capture uncaught failures', () {
    final isolated = CrashReportService.createForTesting()
      ..directoryForTesting = directory;
    final previousFlutterHandler = FlutterError.onError;
    final previousPlatformHandler = PlatformDispatcher.instance.onError;
    try {
      isolated.installHandlers();
      final flutterHandler = FlutterError.onError;
      expect(flutterHandler, isNotNull);
      flutterHandler!(
        FlutterErrorDetails(
          exception: StateError('framework failure'),
          stack: StackTrace.fromString('framework stack'),
        ),
      );
      final platformHandler = PlatformDispatcher.instance.onError;
      expect(platformHandler, isNotNull);
      expect(
        platformHandler!(
          StateError('platform failure'),
          StackTrace.fromString('platform stack'),
        ),
        isTrue,
      );
      expect(isolated.reports.value, hasLength(2));
      expect(isolated.reports.value.first.text, contains('framework failure'));
      expect(isolated.reports.value.last.text, contains('platform failure'));
    } finally {
      FlutterError.onError = previousFlutterHandler;
      PlatformDispatcher.instance.onError = previousPlatformHandler;
      isolated.reports.dispose();
    }
  });

  test(
    'startup guard captures preflight errors and invokes recovery callback',
    () async {
      final isolated = CrashReportService.createForTesting()
        ..directoryForTesting = directory;
      Object? recoveredError;
      await isolated.runGuardedStartup(
        () async => throw StateError('glass preflight failed'),
        onError: (error, stack) => recoveredError = error,
      );

      expect(recoveredError, isA<StateError>());
      expect(isolated.reports.value, hasLength(1));
      expect(
        isolated.reports.value.single.text,
        contains('glass preflight failed'),
      );
      isolated.reports.dispose();
    },
  );

  test('captures context, stack and bounded trace attachment', () async {
    service.diagnosticAttachmentProvider = () => 'trace-event-1';
    final report = service.captureException(
      StateError('example failure'),
      StackTrace.fromString('frame one\nframe two'),
      context: 'main window',
    );

    expect(report.text, contains('example failure'));
    expect(report.text, contains('frame one'));
    expect(report.text, contains('App version:'));
    expect(report.text, contains('OS:'));
    expect(report.text, contains('Engine:'));
    expect(report.text, contains('Panel: main window'));
    expect(report.text, contains('trace-event-1'));
    expect(report.text, isNot(contains('configDump')));
    expect(await File(service.reportPath).exists(), isTrue);
    expect(service.reports.value, contains(report));
  });

  test('native pending report is surfaced and acknowledged once', () async {
    final pending = File(
      '${directory.path}${Platform.pathSeparator}${CrashReportService.nativePendingFileName}',
    );
    await pending.writeAsString('native crash marker');

    service.loadPendingNativeCrash();
    expect(service.reports.value, hasLength(1));
    expect(service.reports.value.single.previousRun, isTrue);
    expect(service.reports.value.single.text, contains('native crash marker'));
    expect(await pending.exists(), isFalse);
    expect(await File('${pending.path}.acknowledged').exists(), isTrue);

    service.loadPendingNativeCrash();
    expect(service.reports.value, hasLength(1));
  });

  test('native marker remains pending if report persistence fails', () async {
    final reportPathDirectory = Directory(service.reportPath);
    await reportPathDirectory.create();
    final pending = File(
      directory.path +
          Platform.pathSeparator +
          CrashReportService.nativePendingFileName,
    );
    await pending.writeAsString('must not be lost');

    service.loadPendingNativeCrash();

    expect(service.reports.value, hasLength(1));
    expect(await pending.exists(), isTrue);
  });

  test(
    'recursive diagnostic capture does not reenter the attachment provider',
    () {
      final isolated = CrashReportService.createForTesting()
        ..directoryForTesting = directory;
      var attachments = 0;
      isolated.diagnosticAttachmentProvider = () {
        attachments++;
        isolated.captureException('nested error', StackTrace.empty);
        return 'safe attachment';
      };
      final report = isolated.captureException(
        'original error',
        StackTrace.empty,
      );
      expect(attachments, 1);
      expect(report.diagnosticTrace, 'safe attachment');
      expect(isolated.reports.value, [report]);
      isolated.reports.dispose();
    },
  );

  test('opens only an existing report at the service-owned path', () async {
    final opened = <String>[];
    final isolated = CrashReportService.createForTesting(
      openPath: (path) async => opened.add(path),
    )..directoryForTesting = directory;
    expect(await isolated.openReport(), isFalse);
    expect(opened, isEmpty);
    isolated.captureException('error', StackTrace.empty);
    expect(await isolated.openReport(), isTrue);
    expect(opened, [isolated.reportPath]);
    isolated.reports.dispose();
  });

  test('repeated appends remain within the file bound', () async {
    for (var i = 0; i < 24; i++) {
      service.captureException(
        'failure-$i',
        StackTrace.fromString('s' * 80000),
      );
    }
    expect(
      await File(service.reportPath).length(),
      lessThanOrEqualTo(CrashReportService.maxFileBytes),
    );
  });
}
