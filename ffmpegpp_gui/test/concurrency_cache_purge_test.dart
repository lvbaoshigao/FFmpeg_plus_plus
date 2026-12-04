import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/task_process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

class _Process extends Fake implements Process {
  final exited = Completer<int>();
  @override
  Stream<List<int>> get stdout => const Stream.empty();
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  Future<int> get exitCode => exited.future;
  @override
  int get pid => 123;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}

Future<File> _oldFile(String path) async {
  final file = await File(path).writeAsString('protected');
  await file.setLastModified(DateTime.now().subtract(const Duration(days: 1)));
  return file;
}

void main() {
  test(
    'legacy purge preserves a removed task input until its process settles',
    () async {
      final root = await Directory.systemTemp.createTemp('purge-run-');
      final input = await _oldFile('${root.path}/ffmpegpp_import_source.mp4');
      final state = AppState.forImportCleanupTest(cacheDirectory: root);
      final process = _Process();
      final started = Completer<void>();
      final drained = Completer<void>();
      state.setTaskProcessRunnerForTest(
        TaskProcessRunner(
          killDelay: const Duration(hours: 1),
          starter: (_, _) async {
            started.complete();
            return process;
          },
        ),
      );
      state.addListener(() {
        if (started.isCompleted && !state.processing && !drained.isCompleted) {
          drained.complete();
        }
      });
      addTearDown(() async {
        if (!process.exited.isCompleted) process.exited.complete(0);
        await drained.future.timeout(const Duration(seconds: 5));
        state.dispose();
        await root.delete(recursive: true);
      });
      state.addTaskForTest(
        TaskInfo(
          id: 'extract',
          videoId: 'source',
          filename: 'source.mp4',
          inputPath: input.path,
          outputPath: '${root.path}/frames',
          config: TranscodeConfig(),
          pipelineCalls: [
            BackendCall(
              action: 'extract_frames_all',
              params: {
                'input': input.path,
                'output_dir': '${root.path}/frames',
              },
            ),
          ],
        ),
      );
      await state.processNextTask();
      await started.future.timeout(const Duration(seconds: 5));
      state.removeTask('extract');
      expect(state.tasks, isEmpty);
      expect(await state.purgeImportCachesNow(), 0);
      expect(await input.exists(), isTrue);
      process.exited.complete(0);
      await drained.future.timeout(const Duration(seconds: 5));
      expect(await input.exists(), isFalse);
    },
  );

  test(
    'legacy purge retains an import copy before it enters the library',
    () async {
      final root = await Directory.systemTemp.createTemp('purge-import-');
      final state = AppState.forImportCleanupTest(cacheDirectory: root);
      final input = await _oldFile('${root.path}/ffmpegpp_import_copy.mp4');
      final release = Completer<void>();
      addTearDown(() async {
        state.dispose();
        await root.delete(recursive: true);
      });
      final importing = state.withMediaImport(() => release.future);
      expect(await state.purgeImportCachesNow(), 0);
      expect(await input.exists(), isTrue);
      release.complete();
      await importing;
      expect(await state.purgeImportCachesNow(), greaterThan(0));
      expect(await input.exists(), isFalse);
    },
  );

  test(
    'legacy purge cannot delete matching files in unrelated subdirectories',
    () async {
      final root = await Directory.systemTemp.createTemp('purge-scope-');
      final nested = await Directory('${root.path}/user-files').create();
      final orphan = await _oldFile('${root.path}/ffmpegpp_import_orphan.mp4');
      final userFile = await _oldFile(
        '${nested.path}/ffmpegpp_import_original.mp4',
      );
      final state = AppState.forImportCleanupTest(cacheDirectory: root);
      addTearDown(() async {
        state.dispose();
        await root.delete(recursive: true);
      });
      expect(await state.purgeImportCachesNow(), greaterThan(0));
      expect(await orphan.exists(), isFalse);
      expect(await userFile.exists(), isTrue);
    },
  );
}
