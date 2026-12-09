import 'dart:async';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/island_presentation.dart';
import 'package:ffmpegpp_gui/services/island_progress.dart';
import 'package:flutter_test/flutter_test.dart';

TaskInfo _task(
  String id, {
  TaskStatus status = TaskStatus.processing,
  double progress = 30,
  String speed = '',
  String remaining = '',
}) => TaskInfo(
  id: id,
  videoId: id,
  filename: '$id.mp4',
  inputPath: '/input/$id.mp4',
  outputPath: '/output/$id.mp4',
  config: TranscodeConfig(),
  status: status,
  progress: progress,
  speed: speed,
  remaining: remaining,
);

void main() {
  testWidgets('sender serializes send, end and a new task', (tester) async {
    final sent = Completer<bool?>();
    final cancelled = Completer<void>();
    final events = <String>[];
    final sender = IslandProgressSender(
      send: (value) {
        events.add(value.taskId);
        return value.taskId == 'first' ? sent.future : Future.value(true);
      },
      end: () {
        events.add('end');
        return cancelled.future;
      },
      now: tester.binding.clock.now,
    );
    sender.syncTasks([_task('first')]);
    sender.end();
    sender.syncTasks([_task('next')]);
    expect(events, ['first']);
    sent.complete(true);
    await tester.pump();
    expect(events, ['first', 'end']);
    cancelled.complete();
    await tester.pump();
    expect(events, ['first', 'end', 'next']);
    sender.end();
    await tester.pump();
  });

  for (final sendSucceeded in [true, false]) {
    testWidgets(
      'failed cancellation retries on the next idle event (send=$sendSucceeded)',
      (tester) async {
        var ends = 0;
        final sender = IslandProgressSender(
          send: (_) async => sendSucceeded,
          end: () async {
            ends++;
            if (ends == 1) throw StateError('provider unavailable');
          },
          now: tester.binding.clock.now,
        );
        sender.syncTasks([_task('first')]);
        await tester.pump();
        sender.end();
        await tester.pump();
        expect(ends, 1);
        await tester.pump(const Duration(seconds: 10));
        expect(ends, 1, reason: 'failed cancellation must not retry by itself');

        sender.syncTasks(const []);
        await tester.pump();
        expect(ends, 2);
        sender.end();
        await tester.pump();
        expect(ends, 2, reason: 'successful cleanup releases card ownership');
      },
    );
  }

  testWidgets('failed cancellation preserves send, resume and end ordering', (
    tester,
  ) async {
    final firstSend = Completer<bool?>();
    final failedEnd = Completer<void>();
    final resumedSend = Completer<bool?>();
    final events = <String>[];
    var ends = 0;
    final sender = IslandProgressSender(
      send: (value) {
        events.add(value.taskId);
        return switch (value.taskId) {
          'first' => firstSend.future,
          'resumed' => resumedSend.future,
          _ => Future.value(true),
        };
      },
      end: () {
        ends++;
        events.add('end$ends');
        return ends == 1 ? failedEnd.future : Future.value();
      },
      now: tester.binding.clock.now,
    );
    sender.syncTasks([_task('first')]);
    sender.end();
    sender.syncTasks([_task('resumed')]);
    expect(events, ['first']);
    firstSend.complete(true);
    await tester.pump();
    expect(events, ['first', 'end1']);
    failedEnd.completeError(StateError('provider unavailable'));
    await tester.pump();
    expect(events, ['first', 'end1', 'resumed']);

    sender.end();
    sender.syncTasks([_task('latest')]);
    await tester.pump();
    expect(events, ['first', 'end1', 'resumed']);
    resumedSend.complete(false);
    await tester.pump();
    expect(events, ['first', 'end1', 'resumed', 'end2', 'latest']);
    sender.end();
    await tester.pump();
    expect(events, ['first', 'end1', 'resumed', 'end2', 'latest', 'end3']);
  });

  for (final throws in [false, true]) {
    testWidgets('failed sends throttle retries (throws=$throws)', (
      tester,
    ) async {
      final values = <IslandPresentation>[];
      final sender = IslandProgressSender(
        send: (value) async {
          values.add(value);
          if (throws) throw StateError('permission unavailable');
          return false;
        },
        end: () async {},
        now: tester.binding.clock.now,
      );
      sender.syncTasks([_task('first', progress: 1)]);
      await tester.pump();
      for (var progress = 2; progress <= 10; progress++) {
        sender.syncTasks([_task('first', progress: progress.toDouble())]);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(values, hasLength(1));
      await tester.pump(const Duration(milliseconds: 100));
      expect(values, hasLength(2));
      expect(values.last.progress, 10);
      sender.end();
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(values, hasLength(2));
    });
  }

  testWidgets('sender merges heartbeats and never repeats identical content', (
    tester,
  ) async {
    final values = <IslandPresentation>[];
    final sender = IslandProgressSender(
      send: (value) async {
        values.add(value);
        return true;
      },
      end: () async {},
      now: tester.binding.clock.now,
    );
    final first = _task('first');
    sender.syncTasks([first]);
    await tester.pump();
    sender.syncTasks([first.copyWith(progress: 31)]);
    sender.syncTasks([first.copyWith(progress: 37, speed: '2.0x')]);
    await tester.pump(const Duration(milliseconds: 999));
    expect(values, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(values, hasLength(2));
    expect(values.last.progress, 37);
    expect(values.last.speed, '2.0x');
    sender.syncTasks([first.copyWith(progress: 37, speed: '2.0x')]);
    await tester.pump(const Duration(seconds: 5));
    expect(values, hasLength(2));
    sender.end();
    await tester.pump();
  });

  testWidgets('selection stays stable through concurrent updates and history', (
    tester,
  ) async {
    final values = <IslandPresentation>[];
    var ends = 0;
    final sender = IslandProgressSender(
      send: (value) async {
        values.add(value);
        return true;
      },
      end: () async {
        ends++;
      },
      now: tester.binding.clock.now,
    );
    final first = _task('first');
    final second = _task('second');
    final history = _task(
      'history',
      status: TaskStatus.completed,
      progress: 100,
    );
    final queued = _task('queued', status: TaskStatus.pending, progress: 0);
    sender.syncTasks([history, first, second, queued]);
    await tester.pump();
    sender.syncTasks([second.copyWith(progress: 80), history, first, queued]);
    await tester.pump(const Duration(seconds: 2));
    expect(values.map((value) => value.taskId), ['first']);
    expect(values.single.queueCount, 1);
    sender.syncTasks([
      first.copyWith(status: TaskStatus.paused),
      second,
      queued,
    ]);
    await tester.pump();
    expect(values.last.taskId, 'second');
    sender.syncTasks([
      first.copyWith(status: TaskStatus.paused),
      history,
      queued,
    ]);
    await tester.pump();
    expect(values.last.scene, IslandScene.paused);
    sender.syncTasks([history, queued]);
    await tester.pump();
    expect(values.last.scene, IslandScene.queued);
    expect(values.last.primaryText, '1 项');
    sender.syncTasks([history]);
    await tester.pump();
    expect(ends, 1);
    sender.end();
    await tester.pump();
    expect(ends, 1);
  });

  testWidgets('ending an unused sender never calls the platform cancel', (
    tester,
  ) async {
    var ends = 0;
    final sender = IslandProgressSender(
      send: (_) async => true,
      end: () async {
        ends++;
      },
    );
    sender.end();
    sender.syncTasks([_task('history', status: TaskStatus.completed)]);
    await tester.pump();
    expect(ends, 0);
  });

  for (final progress in [0.0, -1.0, double.nan, double.infinity]) {
    test('unknown progress $progress does not become 0% or 100%', () {
      final value = IslandPresentation.fromTask(
        _task('unknown', progress: progress, speed: '2.0x', remaining: '00:10'),
      );
      expect(value.indeterminate, isTrue);
      expect(value.primaryText, '处理中');
      expect(value.speed, isNull);
      expect(value.remaining, isNull);
    });
  }

  test(
    'processing rounds down to 99 until real finalizing and strips stale ETA',
    () {
      final processing = IslandPresentation.fromTask(
        _task('first', progress: 99.9, speed: '2.0x', remaining: '00:10'),
      );
      expect(processing.progress, 99);
      expect(processing.remaining, '00:10');
      final finalizing = IslandPresentation.fromTask(
        _task('first', progress: 100, speed: '2.0x', remaining: '00:10'),
      );
      expect(finalizing.scene, IslandScene.finalizing);
      expect(finalizing.primaryText, '100%');
      expect(finalizing.speed, isNull);
      expect(finalizing.remaining, isNull);
    },
  );
}
