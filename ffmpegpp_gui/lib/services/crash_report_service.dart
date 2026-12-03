import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'shell_open.dart';

/// A shareable crash report that excludes application configuration.
@immutable
class CrashReport {
  const CrashReport({
    required this.id,
    required this.timestamp,
    required this.appVersion,
    required this.operatingSystem,
    required this.operatingSystemVersion,
    required this.engineContext,
    required this.panelContext,
    required this.error,
    required this.stackTrace,
    this.diagnosticTrace,
    this.previousRun = false,
  });

  final String id;
  final DateTime timestamp;
  final String appVersion;
  final String operatingSystem;
  final String operatingSystemVersion;
  final String engineContext;
  final String panelContext;
  final String error;
  final String stackTrace;
  final String? diagnosticTrace;
  final bool previousRun;

  String get text {
    final out = StringBuffer()
      ..writeln('FFmpeg++ crash report')
      ..writeln('Timestamp: ${timestamp.toIso8601String()}')
      ..writeln('App version: $appVersion')
      ..writeln('OS: $operatingSystem $operatingSystemVersion')
      ..writeln('Engine: $engineContext')
      ..writeln('Panel: $panelContext')
      ..writeln('Previous run: $previousRun')
      ..writeln()
      ..writeln('Error:')
      ..writeln(error)
      ..writeln()
      ..writeln('Stack trace:')
      ..writeln(stackTrace.isEmpty ? '(not available)' : stackTrace);
    if (diagnosticTrace case final trace? when trace.isNotEmpty) {
      out
        ..writeln()
        ..writeln('Diagnostic trace attachment:')
        ..writeln(trace);
    }
    return out.toString();
  }
}

/// Captures uncaught Dart/Flutter errors into bounded writable local storage.
class CrashReportService {
  CrashReportService._({Future<void> Function(String)? openPath})
    : _openPath = openPath ?? ShellOpen.path;

  @visibleForTesting
  static CrashReportService createForTesting({
    Future<void> Function(String)? openPath,
  }) => CrashReportService._(openPath: openPath);

  final Future<void> Function(String) _openPath;

  /// Open only the locally persisted report, never text supplied by an error.
  Future<bool> openReport() async {
    try {
      if (!await File(reportPath).exists()) return false;
      await _openPath(reportPath);
      return true;
    } catch (_) {
      return false;
    }
  }

  static final CrashReportService instance = CrashReportService._();
  static const int maxReportChars = 96 * 1024;
  static const int maxFileBytes = 1024 * 1024;
  static const int maxInMemoryReports = 8;
  static const String reportFileName = 'reports.txt';
  static const String nativePendingFileName = 'pending-native-crash.txt';

  final ValueNotifier<List<CrashReport>> reports =
      ValueNotifier<List<CrashReport>>(const <CrashReport>[]);
  Directory? _directoryOverride;
  bool _handlersInstalled = false;
  bool _insideHandler = false;
  bool _lastAppendSucceeded = false;
  int _nextId = 0;
  String _panelContext = 'main window';

  /// Optional, trace-only attachment; never supply config or full application logs.
  String? Function()? diagnosticAttachmentProvider;

  Directory get crashDirectory =>
      _directoryOverride ?? Directory(_defaultCrashDirectoryPath());
  String get reportPath =>
      '${crashDirectory.path}${Platform.pathSeparator}$reportFileName';

  @visibleForTesting
  set directoryForTesting(Directory directory) =>
      _directoryOverride = directory;

  /// Resolves app-private storage on mobile before the engine begins preflight.
  Future<void> prepareStorage() async {
    if (!Platform.isAndroid) return;
    final support = await getApplicationSupportDirectory();
    _directoryOverride = Directory(
      '${support.path}${Platform.pathSeparator}FFmpeg++${Platform.pathSeparator}crashes',
    );
    _directoryOverride!.createSync(recursive: true);
  }

  void setPanelContext(String context) =>
      _panelContext = _bounded(context, 160);

  /// Install before asynchronous preflight and detached-window early returns.
  void installHandlers() {
    if (_handlersInstalled) return;
    _handlersInstalled = true;
    FlutterError.onError = (details) {
      try {
        FlutterError.presentError(details);
      } catch (_) {}
      _captureGuarded(
        error: details.exceptionAsString(),
        stackTrace: details.stack?.toString() ?? '',
        panelContext: _panelContext,
      );
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      _captureGuarded(
        error: error.toString(),
        stackTrace: stack.toString(),
        panelContext: _panelContext,
      );
      return true;
    };
  }

  /// Reads a native UTF-8 marker once, appends it, then renames it out of pending.
  void loadPendingNativeCrash() {
    _lastAppendSucceeded = false;
    try {
      final pending = File(
        '${crashDirectory.path}${Platform.pathSeparator}$nativePendingFileName',
      );
      if (!pending.existsSync()) return;
      final handle = pending.openSync(mode: FileMode.read);
      late final String contents;
      try {
        final length = handle.lengthSync();
        final start = length > maxReportChars ? length - maxReportChars : 0;
        handle.setPositionSync(start);
        contents = utf8.decode(
          handle.readSync(length - start),
          allowMalformed: true,
        );
      } finally {
        handle.closeSync();
      }
      if (contents.trim().isNotEmpty) {
        _captureGuarded(
          error:
              'Previous native crash report:\n${_bounded(contents, maxReportChars ~/ 2)}',
          stackTrace: '(native crash details supplied by the native runtime)',
          panelContext: 'startup · native previous-run report',
          previousRun: true,
        );
        if (!_lastAppendSucceeded) return;
      }
      try {
        final acknowledged = File('${pending.path}.acknowledged');
        if (acknowledged.existsSync()) acknowledged.deleteSync();
        pending.renameSync(acknowledged.path);
      } catch (_) {
        // Keep the pending source if it cannot be safely acknowledged.
      }
    } catch (_) {
      // Storage failure must not prevent startup.
    }
  }

  /// Runs asynchronous startup work behind a catch boundary so failures can be
  /// rendered by a minimal recovery app instead of escaping before runApp.
  Future<void> runGuardedStartup(
    Future<void> Function() startup, {
    required void Function(Object error, StackTrace stackTrace) onError,
  }) async {
    try {
      await startup();
    } catch (error, stackTrace) {
      captureException(error, stackTrace, context: 'application startup');
      try {
        onError(error, stackTrace);
      } catch (_) {
        // The recovery callback must not create a second uncaught startup error.
      }
    }
  }

  CrashReport captureException(
    Object error,
    StackTrace stackTrace, {
    String? context,
  }) => _captureGuarded(
    error: error.toString(),
    stackTrace: stackTrace.toString(),
    panelContext: context ?? _panelContext,
  );

  CrashReport _captureGuarded({
    required String error,
    required String stackTrace,
    required String panelContext,
    bool previousRun = false,
  }) {
    if (_insideHandler) {
      return _makeReport(
        error: 'Secondary error while recording a crash report.',
        stackTrace: '',
        panelContext: panelContext,
        previousRun: previousRun,
        includeDiagnostic: false,
      );
    }
    _insideHandler = true;
    try {
      final report = _makeReport(
        error: error,
        stackTrace: stackTrace,
        panelContext: panelContext,
        previousRun: previousRun,
      );
      _lastAppendSucceeded = false;
      try {
        _appendBounded(report.text);
        _lastAppendSucceeded = true;
      } catch (_) {}
      try {
        final updated = <CrashReport>[...reports.value, report];
        reports.value = List<CrashReport>.unmodifiable(
          updated.length > maxInMemoryReports
              ? updated.sublist(updated.length - maxInMemoryReports)
              : updated,
        );
      } catch (_) {}
      return report;
    } finally {
      _insideHandler = false;
    }
  }

  CrashReport _makeReport({
    required String error,
    required String stackTrace,
    required String panelContext,
    bool previousRun = false,
    bool includeDiagnostic = true,
  }) {
    String? trace;
    try {
      if (includeDiagnostic) trace = diagnosticAttachmentProvider?.call();
    } catch (_) {}
    return CrashReport(
      id: '${DateTime.now().microsecondsSinceEpoch}-${_nextId++}',
      timestamp: DateTime.now(),
      appVersion: '6.0.0-beta3+2',
      operatingSystem: Platform.operatingSystem,
      operatingSystemVersion: Platform.operatingSystemVersion,
      engineContext: 'Flutter engine (current isolate)',
      panelContext: _bounded(panelContext, 160),
      error: _bounded(error, maxReportChars ~/ 3),
      stackTrace: _bounded(stackTrace, maxReportChars ~/ 2),
      diagnosticTrace: trace == null ? null : _bounded(trace, 24 * 1024),
      previousRun: previousRun,
    );
  }

  void _appendBounded(String text) {
    final dir = crashDirectory;
    dir.createSync(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}$reportFileName');
    final record = '\n${'=' * 72}\n$text';
    var old = <int>[];
    if (file.existsSync()) {
      final handle = file.openSync(mode: FileMode.read);
      try {
        final length = handle.lengthSync();
        final start = length > maxFileBytes ? length - maxFileBytes : 0;
        handle.setPositionSync(start);
        old = utf8.encode(
          utf8.decode(handle.readSync(length - start), allowMalformed: true),
        );
      } finally {
        handle.closeSync();
      }
    }
    final recordBytes = utf8.encode(record);
    var combined = <int>[...old, ...recordBytes];
    if (combined.length > maxFileBytes) {
      combined = <int>[
        ...utf8.encode('[Earlier crash reports truncated]\n'),
        ...combined.sublist(combined.length - (maxFileBytes - 40)),
      ];
    }
    file.writeAsBytesSync(combined, flush: true);
  }

  void dismiss(String id) => reports.value = List<CrashReport>.unmodifiable(
    reports.value.where((report) => report.id != id),
  );
  void dismissAll() => reports.value = const <CrashReport>[];

  static String _defaultCrashDirectoryPath() {
    final sep = Platform.pathSeparator;
    final String base;
    if (Platform.isWindows) {
      base = Platform.environment['APPDATA'] ?? Directory.systemTemp.path;
    } else if (Platform.isMacOS) {
      base =
          '${Platform.environment['HOME'] ?? Directory.systemTemp.path}$sep'
          'Library$sep'
          'Application Support';
    } else if (Platform.isAndroid) {
      base = Directory.systemTemp.path;
    } else {
      base =
          Platform.environment['XDG_DATA_HOME'] ??
          '${Platform.environment['HOME'] ?? Directory.systemTemp.path}$sep.local$sep'
              'share';
    }
    return '$base$sep'
        'FFmpeg++$sep'
        'crashes';
  }

  static String _bounded(String value, int max) =>
      value.length <= max ? value : '${value.substring(0, max)}\n[truncated]';
}
