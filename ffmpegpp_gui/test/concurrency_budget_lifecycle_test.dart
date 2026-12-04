import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/task_process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

const _deadline = Duration(seconds: 5);

class _ImmediateProcess implements Process {
  _ImmediateProcess(this.code, {this.stdoutText = ''});
  final int code;
  final String stdoutText;
  @override
  int get pid => 10;
  @override
  Future<int> get exitCode async => code;
  @override
  Stream<List<int>> get stdout => stdoutText.isEmpty
      ? const Stream.empty()
      : Stream.value(utf8.encode(stdoutText));
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  IOSink get stdin => throw UnsupportedError('not used');
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}

class _HeldProcess implements Process {
  final exited = Completer<int>();
  final out = StreamController<List<int>>();
  final err = StreamController<List<int>>();
  ProcessSignal? lastSignal;
  @override
  int get pid => 11;
  @override
  Future<int> get exitCode => exited.future;
  @override
  Stream<List<int>> get stdout => out.stream;
  @override
  Stream<List<int>> get stderr => err.stream;
  @override
  IOSink get stdin => throw UnsupportedError('not used');
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    lastSignal = signal;
    if (!exited.isCompleted)
      exited.complete(signal == ProcessSignal.sigkill ? -9 : -15);
    unawaited(out.close());
    unawaited(err.close());
    return true;
  }
}

Map<String, dynamic> _probe() => {
  'format': {'duration': '1'},
  'streams': [
    {
      'index': 0,
      'codec_type': 'video',
      'start_time': '0',
      'duration': '1',
      'width': 16,
      'height': 16,
      'pix_fmt': 'yuv420p',
      'avg_frame_rate': '1/1',
      'nb_frames': '1',
    },
  ],
};

TaskInfo _reverse(String input, String output) => TaskInfo(
  id: 'reverse',
  videoId: 'source',
  filename: 'source.mp4',
  inputPath: input,
  outputPath: output,
  config: TranscodeConfig(),
  pipelineCalls: [
    BackendCall(
      action: 'video_reverse',
      params: {
        'input': input,
        'output': output,
        'options': <String, dynamic>{},
      },
    ),
  ],
);

TaskInfo _copy(String input, String output) => TaskInfo(
  id: 'following',
  videoId: 'source',
  filename: 'source.mp4',
  inputPath: input,
  outputPath: output,
  config: TranscodeConfig(),
  pipelineCalls: [
    BackendCall(
      action: '_file_copy',
      params: {'input': input, 'output': output},
    ),
  ],
);

void main() {
  test(
    'wall-budget stop fails the task and releases the next queue slot',
    () async {
      final root = await Directory.systemTemp.createTemp('budget-queue-');
      final input = await File('${root.path}/source.mp4')
          .writeAsString('source');
      final ffmpegStarted = Completer<void>();
      final held = _HeldProcess();
      final state = AppState()
        ..config.maxConcurrentTasks = 1
        ..taskProcessWallTimeLimitForTest = const Duration(milliseconds: 30);
      state.setTaskProcessRunnerForTest(
        TaskProcessRunner(
          killDelay: const Duration(hours: 1),
          starter: (executable, arguments) async {
            if (arguments.first == '-v') {
              return _ImmediateProcess(0, stdoutText: jsonEncode(_probe()));
            }
            ffmpegStarted.complete();
            return held;
          },
        ),
      );
      final drained = Completer<void>();
      state.addListener(() {
        if (ffmpegStarted.isCompleted &&
            !state.processing &&
            state.tasks.length == 2 &&
            state.tasks.every(
              (task) =>
                  task.status != TaskStatus.pending &&
                  task.status != TaskStatus.processing,
            ) &&
            !drained.isCompleted) {
          drained.complete();
        }
      });
      addTearDown(() async {
        if (!held.exited.isCompleted) held.kill();
        await drained.future.timeout(_deadline);
        state.dispose();
        await root.delete(recursive: true);
      });
      state.addTaskForTest(_reverse(input.path, '${root.path}/reversed.mp4'));
      state.addTaskForTest(_copy(input.path, '${root.path}/copy.mp4'));

      await state.processNextTask();
      await ffmpegStarted.future.timeout(_deadline);
      await drained.future.timeout(_deadline);

      expect(held.lastSignal, ProcessSignal.sigterm);
      expect(
        state.tasks.firstWhere((task) => task.id == 'reverse').status,
        TaskStatus.failed,
      );
      expect(
        state.tasks.firstWhere((task) => task.id == 'reverse').error,
        contains('600-second wall-time budget'),
      );
      expect(
        state.tasks.firstWhere((task) => task.id == 'following').status,
        TaskStatus.completed,
      );
      expect(await File('${root.path}/copy.mp4').readAsString(), 'source');
      expect(state.processing, isFalse);
    },
  );

  test(
    'manual cancel during the same budget window remains cancelled',
    () async {
      final root = await Directory.systemTemp.createTemp('budget-cancel-');
      final input = await File('${root.path}/source.mp4')
          .writeAsString('source');
      final ffmpegStarted = Completer<void>();
      final held = _HeldProcess();
      final state = AppState()
        ..taskProcessWallTimeLimitForTest = const Duration(seconds: 30);
      state.setTaskProcessRunnerForTest(
        TaskProcessRunner(
          killDelay: const Duration(hours: 1),
          starter: (executable, arguments) async {
            if (arguments.first == '-v') {
              return _ImmediateProcess(0, stdoutText: jsonEncode(_probe()));
            }
            ffmpegStarted.complete();
            return held;
          },
        ),
      );
      final drained = Completer<void>();
      state.addListener(() {
        if (ffmpegStarted.isCompleted &&
            !state.processing &&
            state.tasks.single.status == TaskStatus.cancelled &&
            !drained.isCompleted) {
          drained.complete();
        }
      });
      addTearDown(() async {
        if (!held.exited.isCompleted) held.kill();
        await drained.future.timeout(_deadline);
        state.dispose();
        await root.delete(recursive: true);
      });
      state.addTaskForTest(_reverse(input.path, '${root.path}/reversed.mp4'));
      await state.processNextTask();
      await ffmpegStarted.future.timeout(_deadline);
      state.cancelTask('reverse');
      await drained.future.timeout(_deadline);
      expect(state.tasks.single.status, TaskStatus.cancelled);
      expect(state.processing, isFalse);
    },
  );
}
