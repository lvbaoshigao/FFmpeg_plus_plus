import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/island_presentation.dart';
import 'package:flutter_test/flutter_test.dart';

TaskInfo _task({
  String id = 'task',
  String filename = 'input.mp4',
  TaskStatus status = TaskStatus.processing,
  double progress = 0,
  String speed = '',
  String remaining = '',
  int frame = 0,
  List<BackendCall>? calls,
  List<double> callProgresses = const [],
  int currentCallIndex = 0,
}) => TaskInfo(
  id: id,
  videoId: 'video',
  filename: filename,
  inputPath: filename,
  outputPath: 'output.mp4',
  config: TranscodeConfig(),
  status: status,
  progress: progress,
  speed: speed,
  remaining: remaining,
  frame: frame,
  pipelineCalls: calls,
  callProgresses: callProgresses,
  currentCallIndex: currentCallIndex,
);

List<BackendCall> _calls() => [
  BackendCall(action: 'transcode', params: {}),
  BackendCall(action: 'image_convert', params: {}),
];

void main() {
  test(
    'processing uses a measured percent and independent valid telemetry',
    () {
      final value = IslandPresentation.fromTask(
        _task(progress: 68, speed: ' 1.25x ', remaining: ' 00:01:20 '),
        queueCount: 2,
      );
      expect(value.scene, IslandScene.processing);
      expect(value.taskId, 'task');
      expect(value.progress, 68);
      expect(value.primaryText, '68%');
      expect(value.title, contains('input.mp4'));
      expect(value.secondaryText, '1.25x · 剩余 00:01:20 · 等待 2 项');
      expect(value.speed, '1.25x');
      expect(value.remaining, '00:01:20');
      expect(value.queueCount, 2);
      expect(value.indeterminate, isFalse);
    },
  );

  test(
    'initial progress and misleading filenames never invent a task state',
    () {
      final value = IslandPresentation.fromTask(
        _task(
          filename: '已完成_失败_100%.png',
          speed: '2x',
          remaining: '00:20',
          frame: 480,
        ),
      );
      expect(value.scene, IslandScene.processing);
      expect(value.indeterminate, isTrue);
      expect(value.primaryText, '处理中');
      expect(value.speed, isNull);
      expect(value.remaining, isNull);
    },
  );

  test(
    'a pipeline stage change suppresses stale telemetry and synthetic percent',
    () {
      final value = IslandPresentation.fromTask(
        _task(
          calls: _calls(),
          currentCallIndex: 1,
          callProgresses: [1, 0],
          progress: 50,
          speed: '2x',
          remaining: '00:20',
        ),
      );
      expect(value.scene, IslandScene.processing);
      expect(value.indeterminate, isTrue);
      expect(value.primaryText, '处理中');
      expect(value.secondaryText, isEmpty);
      expect(value.title, contains('步骤 2/2'));
    },
  );

  test(
    'pipeline percentage aggregates actual expanded steps and scopes ETA',
    () {
      final value = IslandPresentation.fromTask(
        _task(
          calls: _calls(),
          currentCallIndex: 3,
          callProgresses: [1, 1, 1, 0.2],
          progress: 20,
          remaining: '00:09',
        ),
      );
      expect(value.progress, 80);
      expect(value.primaryText, '80%');
      expect(value.title, contains('步骤 4/4'));
      expect(value.secondaryText, '本步骤剩余 00:09');
    },
  );

  test('rounding near completion does not turn processing into finalizing', () {
    final value = IslandPresentation.fromTask(_task(progress: 99.9));
    expect(value.scene, IslandScene.processing);
    expect(value.primaryText, '99%');
  });

  test(
    'real completion of encoding is finalizing until TaskStatus completes',
    () {
      for (final task in [
        _task(progress: 100, speed: '0.00x', remaining: '00:00:00'),
        _task(calls: _calls(), callProgresses: [1, 1], progress: 40),
      ]) {
        final value = IslandPresentation.fromTask(task);
        expect(value.scene, IslandScene.finalizing);
        expect(value.progress, 100);
        expect(value.primaryText, '100%');
        expect(value.indeterminate, isFalse);
        expect(value.speed, isNull);
        expect(value.remaining, isNull);
      }
    },
  );

  test(
    'paused tasks without measured progress never create a zero-percent bar',
    () {
      final value = IslandPresentation.fromTask(
        _task(status: TaskStatus.paused, speed: '2x', remaining: '00:20'),
      );
      expect(value.scene, IslandScene.paused);
      expect(value.indeterminate, isTrue);
      expect(value.primaryText, '已暂停');
      expect(value.speed, isNull);
      expect(value.remaining, isNull);
    },
  );

  test('queued paused and terminal states have distinct structured scenes', () {
    const scenes = {
      TaskStatus.pending: IslandScene.queued,
      TaskStatus.paused: IslandScene.paused,
      TaskStatus.completed: IslandScene.completed,
      TaskStatus.failed: IslandScene.failed,
      TaskStatus.cancelled: IslandScene.cancelled,
    };
    final titles = <String>{};
    for (final entry in scenes.entries) {
      final value = IslandPresentation.fromTask(
        _task(status: entry.key, progress: 42, speed: '2x', remaining: '00:20'),
        queueCount: 3,
      );
      expect(value.scene, entry.value);
      expect(value.indeterminate, isFalse);
      expect(value.speed, isNull);
      expect(value.remaining, isNull);
      titles.add(value.title);
      if (entry.key == TaskStatus.pending) expect(value.primaryText, '3 项');
      if (entry.key == TaskStatus.paused) expect(value.primaryText, '42%');
      if (entry.key == TaskStatus.completed) expect(value.primaryText, '100%');
    }
    expect(titles, hasLength(scenes.length));
  });

  test(
    'invalid percentages stay indeterminate and invalid telemetry is omitted',
    () {
      for (final progress in [double.nan, double.infinity, -1.0, 0.0]) {
        final value = IslandPresentation.fromTask(_task(progress: progress));
        expect(value.indeterminate, isTrue);
        expect(value.progress, 0);
      }
      for (final invalid in [
        '',
        'N/A',
        '--',
        'unknown',
        '-1',
        'NaN',
        'Infinity',
      ]) {
        final value = IslandPresentation.fromTask(
          _task(progress: 50, speed: invalid, remaining: invalid),
        );
        expect(value.secondaryText, isEmpty);
      }
      expect(
        IslandPresentation.fromTask(_task(progress: 50, speed: '0.00x')).speed,
        isNull,
      );
      expect(
        IslandPresentation.fromTask(_task(progress: 50, remaining: '00:99'))
            .remaining,
        isNull,
      );
    },
  );

  test(
    'active selection ignores terminal history and prefers processing work',
    () {
      final completed = _task(id: 'done', status: TaskStatus.completed);
      final pending = _task(id: 'pending', status: TaskStatus.pending);
      final paused = _task(id: 'paused', status: TaskStatus.paused);
      final running = _task(id: 'running');
      expect(
        IslandPresentation.selectTask([
          completed,
          paused,
          pending,
          running,
        ], preferredTaskId: 'paused'),
        same(running),
      );
      expect(
        IslandPresentation.selectTask([completed, pending, paused]),
        same(paused),
      );
      expect(
        IslandPresentation.selectTask([completed, pending]),
        same(pending),
      );
      expect(IslandPresentation.selectTask([completed]), isNull);
    },
  );

  test('concurrent active task selection remains stable by task identity', () {
    final first = _task(id: 'first');
    final second = _task(id: 'second');
    expect(
      IslandPresentation.selectTask([first, second], preferredTaskId: 'second'),
      same(second),
    );
  });
}
