import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/project_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/backend_client.dart';
import 'package:ffmpegpp_gui/services/cache_cleanup.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _MemoryConfig extends ConfigService {
  @override
  Future<void> saveTaskHistory(List<Map<String, dynamic>> entries) async {}
}

class _State extends AppState {
  final memory = _MemoryConfig();

  @override
  ConfigService get configService => memory;
}

class _CopyState extends _State {
  // Create both gates on first use in the real I/O zone, not in the widget
  // fake-clock zone: runAsync must be able to deliver their completion.
  late final added = Completer<List<String>>();
  late final finishAdding = Completer<void>();

  @override
  Future<void> addVideos(List<String> paths) async {
    added.complete(List.of(paths));
    await finishAdding.future;
  }
}

class _ProbeBackend extends BackendClient {
  _ProbeBackend(super.process);

  final started = Completer<void>();
  final reply = Completer<Map<String, dynamic>>();

  @override
  Future<Map<String, dynamic>> probe(String filepath) {
    if (!started.isCompleted) started.complete();
    return reply.future;
  }
}

class _ProbeState extends _State {
  late final probeBackend = _ProbeBackend(pythonProcess);

  @override
  BackendClient get backend => probeBackend;
}

final class _StreamFile extends PlatformFile {
  _StreamFile(this.name, this.stream);

  @override
  final String name;
  final Stream<Uint8List> stream;
  final readStarted = Completer<void>();

  @override
  Uri get uri => Uri.parse('content://test/$name');
  @override
  Never get xFile => throw UnsupportedError('Stream access only');
  @override
  int? lengthSync() => null;
  @override
  Future<int?> length() async => null;
  @override
  Future<Uint8List> readAsBytes() =>
      throw UnsupportedError('Stream access only');
  @override
  Stream<Uint8List> readAsByteStream() async* {
    readStarted.complete();
    yield* stream;
  }
}

class _Picker extends FilePickerPlatform {
  final result = Completer<List<PlatformFile>>();
  bool activeBeforePicking = false;
  bool Function()? isImporting;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) {
    activeBeforePicking = isImporting?.call() ?? false;
    return result.future;
  }
}

class _ControlledProcess extends NativeProcessManager {
  final started = Completer<void>();
  final reply = Completer<Map<String, dynamic>>();

  @override
  bool get isRunning => true;

  @override
  Future<Map<String, dynamic>> requestWithId(
    String id,
    String action, [
    Map<String, dynamic>? params,
  ]) {
    if (!started.isCompleted) started.complete();
    return reply.future;
  }

  @override
  Future<Map<String, dynamic>> resume(List<String> ids) async => {
    'success': true,
  };

  @override
  void cancel([List<String>? taskIds]) {
    // Signaling cancellation must not pretend the native request has exited.
  }

  void finish() {
    if (!reply.isCompleted) {
      reply.complete({'success': false, 'cancelled': true});
    }
  }
}

class _RunState extends _State {
  final process = _ControlledProcess();

  @override
  NativeProcessManager get pythonProcess => process;
}

CacheCleanupService _cleanup(Directory root, AppState state) =>
    CacheCleanupService(
      cacheDirectories: [() async => root],
      importedAssetsDirectory: () async => Directory('${root.path}/assets'),
      importsInProgress: () => state.importingMedia,
      referencedPaths: () => {
        for (final task in state.cacheProtectedTaskSnapshots) ...[
          task.inputPath,
          task.outputPath,
        ],
      },
    );

Future<GlobalKey<ProjectPageState>> _mountProject(
  WidgetTester tester,
  AppState state,
) async {
  final previousMobile = debugIsMobilePlatformOverride;
  debugIsMobilePlatformOverride = true;
  state.config
    ..language = 'en'
    ..glassEffect = 'gray'
    ..cardStyle = 'gray'
    ..menuStyle = 'gray'
    ..pillStyle = 'gray';
  final key = GlobalKey<ProjectPageState>();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
    debugIsMobilePlatformOverride = previousMobile;
  });
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: ProjectPage(key: key),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return key;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'nested imports retain protection and return the operation result',
    () async {
      final state = _State();
      addTearDown(state.dispose);
      final observed = <bool>[];
      state.addListener(() => observed.add(state.importingMedia));
      final result = await state.withMediaImport(() async {
        expect(state.importingMedia, isTrue);
        final inner = await state.withMediaImport(() async => 42);
        expect(state.importingMedia, isTrue);
        return inner;
      });
      expect(result, 42);
      expect(state.importingMedia, isFalse);
      expect(observed, [true, true, true, false]);
    },
  );

  test(
    'overlapping imports and exceptions release only their own lease',
    () async {
      final state = _State();
      addTearDown(state.dispose);
      final first = Completer<void>();
      final second = Completer<void>();
      final firstImport = state.withMediaImport(() => first.future);
      final secondImport = state.withMediaImport(() => second.future);
      first.complete();
      await firstImport;
      expect(state.importingMedia, isTrue);
      final failed = expectLater(secondImport, throwsStateError);
      second.completeError(StateError('copy failed'));
      await failed;
      expect(state.importingMedia, isFalse);
      await expectLater(
        state.withMediaImport<void>(() => throw StateError('picker failed')),
        throwsStateError,
      );
      expect(state.importingMedia, isFalse);
    },
  );

  test(
    'an import finishing after state disposal does not notify listeners',
    () async {
      final state = _State();
      final finish = Completer<void>();
      final pending = state.withMediaImport(() => finish.future);
      state.dispose();
      finish.complete();
      await pending;
      expect(state.importingMedia, isFalse);
    },
  );

  test('direct addVideos probing also counts as an active import', () async {
    final state = _ProbeState();
    addTearDown(state.dispose);
    final adding = state.addVideos(['/test/input.mp4']);
    await state.probeBackend.started.future;
    expect(state.probingVideos, isTrue);
    expect(state.importingMedia, isTrue);
    state.probeBackend.reply.complete({
      'success': false,
      'error': 'test probe',
    });
    await adding;
    expect(state.probingVideos, isFalse);
    expect(state.importingMedia, isFalse);
  });

  testWidgets('cleanup preserves file A while file B is still being copied', (
    tester,
  ) async {
    final state = _CopyState();
    final page = await _mountProject(tester, state);
    await tester.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('media_import_guard_');
      final chunks = StreamController<Uint8List>();
      final second = _StreamFile('second.mp4', chunks.stream);
      await IOOverrides.runZoned(() async {
        Future<void>? importing;
        try {
          importing = page.currentState!.importPickedFiles(state, [
            _StreamFile(
              'first.mp4',
              Stream.value(Uint8List.fromList([1, 2, 3])),
            ),
            second,
          ]);
          await second.readStarted.future.timeout(const Duration(seconds: 5));
          final first =
              (await root.list().where((entry) => entry is File).toList())
                      .where((entry) => entry.path.contains('first'))
                      .single
                  as File;
          // This copy predates cleanup: the old startedAt check would delete it.
          await first.setLastModified(
            DateTime.now().subtract(const Duration(days: 1)),
          );
          expect(state.probingVideos, isFalse);
          expect(state.importingMedia, isTrue);
          final result = await _cleanup(
            root,
            state,
          ).clear(CacheCleanupScope.caches);
          expect(result.deletedFiles, 0);
          expect(result.retainedFiles, greaterThanOrEqualTo(1));
          expect(await first.readAsBytes(), [1, 2, 3]);
          chunks.add(Uint8List.fromList([4, 5, 6]));
          await chunks.close();
          final added = await state.added.future.timeout(
            const Duration(seconds: 5),
          );
          expect(added, hasLength(2));
          expect(state.importingMedia, isTrue);
          state.finishAdding.complete();
          await importing;
          expect(state.importingMedia, isFalse);
          expect(await File(added.last).readAsBytes(), [4, 5, 6]);
          for (final path in added) {
            await File(
              path,
            ).setLastModified(DateTime.now().subtract(const Duration(days: 1)));
          }
          // With the lease released and no library references, cleanup works.
          final idleCleanup = await _cleanup(
            root,
            state,
          ).clear(CacheCleanupScope.caches);
          expect(idleCleanup.deletedFiles, 2);
        } finally {
          if (!chunks.isClosed) unawaited(chunks.close());
          if (!state.finishAdding.isCompleted) state.finishAdding.complete();
          await importing;
          await root.delete(recursive: true);
        }
      }, getSystemTempDirectory: () => root);
    });
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed streaming imports release cleanup protection', (
    tester,
  ) async {
    final state = _CopyState();
    final page = await _mountProject(tester, state);
    await tester.runAsync(() async {
      final root = await Directory.systemTemp.createTemp(
        'failed_media_import_',
      );
      try {
        await IOOverrides.runZoned(() async {
          await page.currentState!.importPickedFiles(state, [
            _StreamFile(
              'broken.mp4',
              Stream<Uint8List>.error(StateError('SAF read failed')),
            ),
          ]);
          expect(state.importingMedia, isFalse);
          expect(state.added.isCompleted, isFalse);
        }, getSystemTempDirectory: () => root);
      } finally {
        await root.delete(recursive: true);
      }
    });
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'picker cancellation releases protection that began before picking',
    (tester) async {
      final state = _State();
      final picker = _Picker()..isImporting = () => state.importingMedia;
      final previous = FilePickerPlatform.instance;
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = previous);
      await _mountProject(tester, state);
      await tester.tap(find.byKey(const ValueKey('project_add_files')));
      await tester.pump();
      expect(picker.activeBeforePicking, isTrue);
      expect(state.importingMedia, isTrue);
      expect(state.probingVideos, isFalse);
      picker.result.complete([]);
      await tester.pumpAndSettle();
      expect(state.importingMedia, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'removed running tasks stay protected until their native request settles',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'cleanup_run_snapshot_',
      );
      final input = await File(
        '${root.path}/ffmpegpp_import_input.mp4',
      ).writeAsBytes([1, 2, 3]);
      await input.setLastModified(
        DateTime.now().subtract(const Duration(days: 1)),
      );
      final state = _RunState();
      final drained = Completer<void>();
      state.addListener(() {
        if (state.process.started.isCompleted &&
            !state.processing &&
            !drained.isCompleted) {
          drained.complete();
        }
      });
      addTearDown(() async {
        state.process.finish();
        await drained.future.timeout(const Duration(seconds: 5));
        state.dispose();
        await root.delete(recursive: true);
      });
      final task = TaskInfo(
        id: 'protected-run',
        videoId: 'video',
        filename: 'input.mp4',
        inputPath: input.path,
        outputPath: '${root.path}/output.mp4',
        config: TranscodeConfig(),
        pipelineCalls: [
          BackendCall(
            action: 'transcode',
            params: {
              'input': input.path,
              'output': '${root.path}/output.mp4',
              'options': <String, dynamic>{},
            },
          ),
        ],
      );
      state.addTaskForTest(task);
      await state.processNextTask();
      await state.process.started.future.timeout(const Duration(seconds: 5));
      state.removeTask(task.id);
      expect(state.tasks, isEmpty);
      final snapshot = state.cacheProtectedTaskSnapshots;
      expect(snapshot.single.inputPath, input.path);
      expect(
        () => (snapshot as List<TaskInfo>).clear(),
        throwsUnsupportedError,
      );
      final result = await _cleanup(
        root,
        state,
      ).clear(CacheCleanupScope.caches);
      expect(result.deletedFiles, 0);
      expect(await input.exists(), isTrue);
      state.process.finish();
      await drained.future.timeout(const Duration(seconds: 5));
      expect(state.cacheProtectedTaskSnapshots, isEmpty);
      expect(
        snapshot,
        hasLength(1),
      ); // The getter returns a snapshot, not a live view.
    },
  );
}
