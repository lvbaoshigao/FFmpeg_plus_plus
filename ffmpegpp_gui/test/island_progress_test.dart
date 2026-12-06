import 'dart:async';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/android_platform.dart';
import 'package:ffmpegpp_gui/services/island_presentation.dart';
import 'package:ffmpegpp_gui/services/island_progress.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TaskInfo _task({
  String id = 'task',
  TaskStatus status = TaskStatus.processing,
  double progress = 20,
  String remaining = '',
}) => TaskInfo(
  id: id,
  videoId: 'video',
  filename: 'input.mp4',
  inputPath: 'input.mp4',
  outputPath: 'output.mp4',
  config: TranscodeConfig(),
  status: status,
  progress: progress,
  remaining: remaining,
);

IslandPresentation _value({
  String id = 'task',
  TaskStatus status = TaskStatus.processing,
  double progress = 20,
  String remaining = '',
}) => IslandPresentation.fromTask(
  _task(id: id, status: status, progress: progress, remaining: remaining),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ffmpegpp/android');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    debugIsAndroidPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets(
    'heartbeat updates coalesce at one second and identical values stop',
    (tester) async {
      final sent = <IslandPresentation>[];
      final sender = IslandProgressSender(
        send: (value) async {
          sent.add(value);
          return true;
        },
        end: () async {},
        now: tester.binding.clock.now,
      );
      sender.report(_value());
      await tester.pump();
      sender.report(_value(progress: 21));
      await tester.pump(const Duration(milliseconds: 400));
      sender.report(_value(progress: 26));
      await tester.pump(const Duration(milliseconds: 599));
      expect(sent.map((value) => value.progress), [20]);
      await tester.pump(const Duration(milliseconds: 1));
      expect(sent.map((value) => value.progress), [20, 26]);
      sender.report(_value(progress: 26));
      await tester.pump(const Duration(seconds: 2));
      expect(sent, hasLength(2));
      // ETA is meaningful even when the rounded percentage is unchanged.
      sender.report(_value(progress: 26, remaining: '00:10'));
      await tester.pump();
      expect(sent.last.remaining, '00:10');
      sender.end();
      await tester.pump();
    },
  );

  testWidgets(
    'task identity scene and progress reset bypass heartbeat throttle',
    (tester) async {
      final sent = <IslandPresentation>[];
      final sender = IslandProgressSender(
        send: (value) async {
          sent.add(value);
          return true;
        },
        end: () async {},
        now: tester.binding.clock.now,
      );
      for (final value in [
        _value(),
        _value(id: 'other'),
        _value(id: 'other', status: TaskStatus.paused),
        _value(id: 'other', progress: 5),
      ]) {
        sender.report(value);
        await tester.pump();
      }
      expect(sent, hasLength(4));
      expect(sent[1].taskId, 'other');
      expect(sent[2].scene, IslandScene.paused);
      expect(sent.last.progress, 5);
      sender.end();
      await tester.pump();
    },
  );

  testWidgets(
    'failed creation still throttles retries and contains exceptions',
    (tester) async {
      var attempts = 0;
      final sender = IslandProgressSender(
        send: (_) async {
          if (++attempts == 1) throw PlatformException(code: 'denied');
          return false;
        },
        end: () async {},
        now: tester.binding.clock.now,
      );
      sender.report(_value());
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        sender.report(_value());
      }
      await tester.pump(const Duration(milliseconds: 999));
      expect(attempts, 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(attempts, 2);
      await tester.pump(const Duration(seconds: 5));
      expect(attempts, 2, reason: 'Failure alone must not create a retry loop');
      sender.end();
      await tester.pump();
    },
  );

  testWidgets(
    'failed updates to a live card are retried rather than deduplicated',
    (tester) async {
      var attempts = 0;
      final sender = IslandProgressSender(
        send: (_) async => ++attempts != 2,
        end: () async {},
        now: tester.binding.clock.now,
      );
      sender.report(_value());
      await tester.pump();
      sender.report(_value(progress: 25));
      await tester.pump(const Duration(seconds: 1));
      expect(attempts, 2);
      sender.report(_value(progress: 25));
      await tester.pump(const Duration(milliseconds: 999));
      expect(attempts, 2);
      await tester.pump(const Duration(milliseconds: 1));
      expect(attempts, 3);
      sender.report(_value(progress: 25));
      await tester.pump(const Duration(seconds: 2));
      expect(attempts, 3);
      sender.end();
      await tester.pump();
    },
  );

  testWidgets('idle cancels a send which has not acknowledged yet', (
    tester,
  ) async {
    final reply = Completer<bool?>();
    final events = <String>[];
    final sender = IslandProgressSender(
      send: (_) {
        events.add('send');
        return reply.future;
      },
      end: () async {
        events.add('end');
      },
      now: tester.binding.clock.now,
    );
    sender.report(_value());
    sender.end();
    expect(events, ['send']);
    reply.complete(true);
    await tester.pump();
    expect(events, ['send', 'end']);
    sender.end();
    await tester.pump();
    expect(events, ['send', 'end']);
  });

  testWidgets(
    'new work waits for stale send and cancellation before publishing',
    (tester) async {
      final oldReply = Completer<bool?>();
      final cancelReply = Completer<void>();
      final events = <String>[];
      final sender = IslandProgressSender(
        send: (value) {
          events.add('send:${value.taskId}');
          return value.taskId == 'old' ? oldReply.future : Future.value(true);
        },
        end: () {
          events.add('end');
          return cancelReply.future;
        },
        now: tester.binding.clock.now,
      );
      sender.report(_value(id: 'old'));
      sender.end();
      sender.report(_value(id: 'new'));
      oldReply.complete(true);
      await tester.pump();
      expect(events, ['send:old', 'end']);
      cancelReply.complete();
      await tester.pump();
      expect(events, ['send:old', 'end', 'send:new']);
      sender.end();
      await tester.pump();
    },
  );

  testWidgets(
    'ending drops a scheduled heartbeat and next session starts immediately',
    (tester) async {
      final events = <String>[];
      final sender = IslandProgressSender(
        send: (value) async {
          events.add('send:${value.progress}');
          return true;
        },
        end: () async {
          events.add('end');
        },
        now: tester.binding.clock.now,
      );
      sender.report(_value());
      await tester.pump();
      sender.report(_value(progress: 25));
      sender.end();
      await tester.pump(const Duration(seconds: 2));
      expect(events, ['send:20', 'end']);
      sender.report(_value(progress: 5));
      await tester.pump();
      expect(events, ['send:20', 'end', 'send:5']);
      sender.end();
      await tester.pump();
    },
  );

  testWidgets(
    'queue sync keeps live work and ends without duplicate terminal notifications',
    (tester) async {
      final sent = <IslandPresentation>[];
      var ends = 0;
      final sender = IslandProgressSender(
        send: (value) async {
          sent.add(value);
          return true;
        },
        end: () async {
          ends++;
        },
        now: tester.binding.clock.now,
      );
      final done = _task(id: 'done', status: TaskStatus.completed);
      final pending = _task(id: 'pending', status: TaskStatus.pending);
      sender.syncTasks([done, pending, _task()]);
      await tester.pump();
      expect(sent.last.taskId, 'task');
      expect(sent.last.queueCount, 1);
      sender.syncTasks([done, pending, _task(status: TaskStatus.paused)]);
      await tester.pump();
      expect(sent.last.scene, IslandScene.paused);
      expect(ends, 0);
      sender.syncTasks([done, pending]);
      await tester.pump();
      expect(sent.last.scene, IslandScene.queued);
      sender.syncTasks([done, _task(status: TaskStatus.failed)]);
      await tester.pump();
      expect(ends, 1);
      expect(sent, hasLength(3));
    },
  );

  test(
    'legacy bridge calls retain exactly the original parameter map',
    () async {
      debugIsAndroidPlatformOverride = true;
      MethodCall? received;
      messenger.setMockMethodCallHandler(channel, (call) async {
        received = call;
        return true;
      });
      expect(
        await AndroidPlatformBridge.islandProgress(
          filename: 'legacy.mp4',
          progress: 42,
        ),
        isTrue,
      );
      expect(received!.method, 'islandProgress');
      expect(received!.arguments, {'filename': 'legacy.mp4', 'progress': 42});
    },
  );

  testWidgets(
    'AppState passes real structured scenes and disposes the island card',
    (tester) async {
      debugIsAndroidPlatformOverride = true;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      final state = AppState();
      state.config.islandProgress = true;
      state.addTaskForTest(
        _task(id: 'waiting', status: TaskStatus.pending, progress: 0),
      );
      await tester.pump();
      expect(calls.last.arguments['scene'], 'queued');
      expect(calls.last.arguments['primaryText'], '1 项');
      state.addTaskForTest(
        _task(id: 'active', progress: 68, remaining: '00:20'),
      );
      await tester.pump();
      final args = calls.last.arguments as Map;
      expect(args['taskId'], 'active');
      expect(args['filename'], 'input.mp4');
      expect(args['scene'], 'processing');
      expect(args['progress'], 68);
      expect(args['primaryText'], '68%');
      expect(args['remaining'], '00:20');
      expect(args['secondaryText'], '剩余 00:20 · 等待 1 项');
      expect(args['queueCount'], 1);
      expect(args['indeterminate'], isFalse);
      expect(args.containsKey('speed'), isFalse);
      state.dispose();
      await tester.pump();
      expect(calls.last.method, 'islandEnd');
      expect(calls.any((call) => call.method == 'notifyTaskDone'), isFalse);
    },
  );

  test('non-Android island entry points do not call MethodChannel', () async {
    debugIsAndroidPlatformOverride = false;
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      calls++;
      return true;
    });
    IslandProgress.syncTasks([_task()]);
    IslandProgress.reportProgress('input.mp4', 20);
    IslandProgress.syncQueueIdle(false);
    expect(
      await AndroidPlatformBridge.islandProgress(
        filename: 'input.mp4',
        progress: 20,
      ),
      isNull,
    );
    expect(calls, 0);
  });
}
