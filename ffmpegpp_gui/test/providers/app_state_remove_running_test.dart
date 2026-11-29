import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryConfig extends ConfigService {
  @override
  Future<void> saveTaskHistory(List<Map<String, dynamic>> entries) async {}
}

class _ControlledProcess extends NativeProcessManager {
  final started = Completer<void>();
  final reply = Completer<Map<String, dynamic>>();
  final cancellations = <List<String>>[];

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
  Future<Map<String, dynamic>> resume(List<String> taskIds) async => {
    'success': true,
  };

  @override
  void cancel([List<String>? taskIds]) {
    cancellations.add(List.of(taskIds ?? const []));
    finish();
  }

  void finish() {
    if (!reply.isCompleted) {
      reply.complete({'success': false, 'cancelled': true});
    }
  }
}

class _State extends AppState {
  final process = _ControlledProcess();
  final memory = _MemoryConfig();

  @override
  NativeProcessManager get pythonProcess => process;

  @override
  ConfigService get configService => memory;
}

void main() {
  test(
    'removing a processing native task cancels its backend request and releases its slot',
    () async {
      final root = await Directory.systemTemp.createTemp('remove_running_');
      final state = _State();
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
      state.addTaskForTest(
        TaskInfo(
          id: 'running-native',
          videoId: 'video',
          filename: 'source.mp4',
          inputPath: '${root.path}/source.mp4',
          outputPath: '${root.path}/output.mp4',
          config: TranscodeConfig(),
          pipelineCalls: [
            BackendCall(
              action: 'transcode',
              params: {
                'input': '${root.path}/source.mp4',
                'output': '${root.path}/output.mp4',
                'options': <String, dynamic>{},
              },
            ),
          ],
        ),
      );
      await state.processNextTask();
      await state.process.started.future;
      expect(state.processing, isTrue);
      expect(state.backend.isTaskRunning('running-native'), isTrue);

      state.removeTask('running-native');

      expect(state.tasks, isEmpty);
      expect(state.process.cancellations, [
        ['running-native'],
      ]);
      await drained.future.timeout(const Duration(seconds: 5));
      expect(state.processing, isFalse);
      expect(state.isTaskRunActiveForTest('running-native'), isFalse);
    },
  );
}
