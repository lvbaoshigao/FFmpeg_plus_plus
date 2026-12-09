import 'dart:async';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/fluid_cloud_progress.dart';
import 'package:ffmpegpp_gui/services/island_progress.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryConfigService extends ConfigService {
  AppConfig _value = AppConfig();

  @override
  AppConfig get config => _value;

  @override
  Future<void> update(AppConfig Function(AppConfig) transform) async {
    _value = transform(_value);
  }

  @override
  void dispose() {}
}

class _NotificationState extends AppState {
  final _memoryConfig = _MemoryConfigService();

  @override
  ConfigService get configService => _memoryConfig;
}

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
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ffmpegpp/android');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late Future<bool?> Function() reply;
  late Future<Object?> Function() endReply;

  List<MethodCall> progressCalls() =>
      calls.where((call) => call.method == 'fluidCloudProgress').toList();
  List<String> methods() => calls.map((call) => call.method).toList();

  setUp(() {
    debugIsAndroidPlatformOverride = true;
    calls = [];
    reply = () async => true;
    endReply = () async => true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'fluidCloudProgress') return reply();
      if (call.method == 'fluidCloudEnd') return endReply();
      if (call.method == 'islandProgress') return true;
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugIsAndroidPlatformOverride = null;
  });

  void fluidTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        FluidCloudProgress.syncQueueIdle(false);
        IslandProgress.syncQueueIdle(false);
        await tester.pump();
      }
    });
  }

  fluidTest('end waits for an unacknowledged send and cancels its card', (
    tester,
  ) async {
    final sent = Completer<bool?>();
    reply = () => sent.future;
    FluidCloudProgress.reportProgress('video.mp4', 30);
    await tester.pump();
    FluidCloudProgress.syncQueueIdle(false);
    await tester.pump();
    final beforeReply = methods();
    sent.complete(true);
    await tester.pump();

    expect(beforeReply, ['fluidCloudProgress']);
    expect(methods(), ['fluidCloudProgress', 'fluidCloudEnd']);
  });

  for (final nativeReturnsFalse in [false, true]) {
    for (final retryWithDispose in [false, true]) {
      fluidTest(
        'failed OPPO end retries without looping (false=$nativeReturnsFalse, dispose=$retryWithDispose)',
        (tester) async {
          var ends = 0;
          endReply = () async {
            ends++;
            if (ends == 1) {
              if (nativeReturnsFalse) return false;
              throw PlatformException(
                code: 'end_failed',
                message: 'Provider unavailable',
              );
            }
            return true;
          };
          final state = _NotificationState();
          var disposed = false;
          try {
            FluidCloudProgress.reportProgress('video.mp4', 30);
            await tester.pump();
            FluidCloudProgress.syncQueueIdle(false);
            await tester.pump();
            expect(ends, 1);
            await tester.pump(const Duration(seconds: 10));
            expect(
              ends,
              1,
              reason: 'failed cleanup must wait for the next explicit end',
            );

            if (retryWithDispose) {
              state.dispose();
              disposed = true;
            } else {
              FluidCloudProgress.syncQueueIdle(false);
            }
            await tester.pump();
            expect(ends, 2);
            FluidCloudProgress.syncQueueIdle(false);
            await tester.pump();
            expect(ends, 2);
          } finally {
            if (!disposed) state.dispose();
          }
        },
      );
    }
  }

  fluidTest('failed sends occupy the throttle window', (tester) async {
    reply = () async => false;
    for (var progress = 1; progress <= 12; progress++) {
      FluidCloudProgress.reportProgress('video.mp4', progress.toDouble());
      await tester.pump();
    }
    expect(progressCalls(), hasLength(1));
    await tester.pump(const Duration(milliseconds: 999));
    expect(progressCalls(), hasLength(1));
  });

  fluidTest('identical content coalesces while a send is pending', (
    tester,
  ) async {
    final sent = Completer<bool?>();
    reply = () => sent.future;
    for (var i = 0; i < 8; i++) {
      FluidCloudProgress.reportProgress('video.mp4', 30);
    }
    await tester.pump();
    sent.complete(true);
    await tester.pump();

    expect(progressCalls(), hasLength(1));
    FluidCloudProgress.reportProgress('video.mp4', 30);
    await tester.pump(const Duration(seconds: 2));
    expect(progressCalls(), hasLength(1));
  });

  fluidTest('unknown progress stays indeterminate without a fake percentage', (
    tester,
  ) async {
    FluidCloudProgress.reportProgress('image.png', double.nan);
    await tester.pump();
    final payload = progressCalls().single.arguments as Map;
    expect(payload['indeterminate'], isTrue);
    expect(payload['primaryText'], '处理中');
    expect(payload['scene'], 'processing');
    expect(payload['primaryText'], isNot(contains('%')));
  });

  fluidTest('disabling OPPO progress cancels its existing card', (
    tester,
  ) async {
    final state = _NotificationState();
    try {
      state.config.fluidCloudProgress = true;
      FluidCloudProgress.reportProgress('video.mp4', 30);
      await tester.pump();
      await state.updateConfig((config) => config..fluidCloudProgress = false);
      await tester.pump();
      expect(methods(), ['fluidCloudProgress', 'fluidCloudEnd']);
    } finally {
      state.dispose();
    }
  });

  fluidTest('dispose cancels a card after an in-flight send resolves', (
    tester,
  ) async {
    final sent = Completer<bool?>();
    reply = () => sent.future;
    final state = _NotificationState();
    FluidCloudProgress.reportProgress('video.mp4', 30);
    await tester.pump();
    state.dispose();
    await tester.pump();
    sent.complete(true);
    await tester.pump();
    expect(methods(), ['fluidCloudProgress', 'fluidCloudEnd']);
  });

  fluidTest('unused OPPO sender never cancels another vendor card', (
    tester,
  ) async {
    IslandProgress.reportProgress('island.mp4', 20);
    await tester.pump();
    FluidCloudProgress.syncQueueIdle(false);
    await tester.pump();
    expect(methods(), ['islandProgress']);
    final state = _NotificationState();
    try {
      await state.updateConfig((config) => config..fluidCloudProgress = false);
      await tester.pump();
      expect(methods().where((method) => method == 'fluidCloudEnd'), isEmpty);
    } finally {
      state.dispose();
    }
  });

  fluidTest(
    'structured snapshots keep one active task with ETA and queue count',
    (tester) async {
      final first = _task('first', speed: '2.5x', remaining: '00:42');
      final second = _task('second');
      final waiting = _task('waiting', status: TaskStatus.pending, progress: 0);
      final history = _task(
        'history',
        status: TaskStatus.completed,
        progress: 100,
      );
      FluidCloudProgress.syncTasks([history, first, second, waiting]);
      await tester.pump();
      FluidCloudProgress.syncTasks([
        second.copyWith(progress: 80),
        first,
        waiting,
      ]);
      await tester.pump();

      expect(progressCalls(), hasLength(1));
      final payload = progressCalls().single.arguments as Map;
      expect(payload, {
        'filename': 'first.mp4',
        'progress': 30,
        'taskId': 'first',
        'scene': 'processing',
        'title': '正在处理 · first.mp4',
        'primaryText': '30%',
        'secondaryText': '2.5x · 剩余 00:42 · 等待 1 项',
        'indeterminate': false,
        'speed': '2.5x',
        'remaining': '00:42',
        'queueCount': 1,
      });

      FluidCloudProgress.syncTasks([
        first.copyWith(status: TaskStatus.paused),
        second,
      ]);
      await tester.pump();
      expect((progressCalls().last.arguments as Map)['taskId'], 'second');
      FluidCloudProgress.syncTasks([history]);
      await tester.pump();
      expect(methods().last, 'fluidCloudEnd');
      expect(progressCalls(), hasLength(2));
    },
  );

  fluidTest(
    'unknown, paused and queued tasks retain honest structured scenes',
    (tester) async {
      final unknown = _task(
        'unknown',
        progress: 0,
        speed: '4.0x',
        remaining: '00:12',
      );
      FluidCloudProgress.syncTasks([unknown]);
      await tester.pump();
      var payload = progressCalls().last.arguments as Map;
      expect(payload['indeterminate'], isTrue);
      expect(payload['primaryText'], '处理中');
      expect(payload.containsKey('remaining'), isFalse);
      expect(payload.containsKey('speed'), isFalse);

      FluidCloudProgress.syncTasks([
        unknown.copyWith(status: TaskStatus.paused),
      ]);
      await tester.pump();
      payload = progressCalls().last.arguments as Map;
      expect(payload['scene'], 'paused');
      expect(payload['primaryText'], '已暂停');
      expect(payload['indeterminate'], isTrue);

      FluidCloudProgress.syncTasks([
        _task('waiting', status: TaskStatus.pending),
      ]);
      await tester.pump();
      payload = progressCalls().last.arguments as Map;
      expect(payload['scene'], 'queued');
      expect(payload['primaryText'], '1 项');
      expect(payload['primaryText'], isNot(contains('%')));
    },
  );

  fluidTest(
    'inactive Island sender does not cancel an OPPO card on config update',
    (tester) async {
      final state = _NotificationState();
      try {
        state.config.fluidCloudProgress = true;
        FluidCloudProgress.reportProgress('video.mp4', 30);
        await tester.pump();
        await state.updateConfig((config) => config..islandProgress = false);
        await tester.pump();
        expect(methods().where((method) => method == 'islandEnd'), isEmpty);
      } finally {
        state.dispose();
      }
    },
  );

  fluidTest('non-Android progress remains a no-op', (tester) async {
    debugIsAndroidPlatformOverride = false;
    FluidCloudProgress.reportProgress('video.mp4', 30);
    FluidCloudProgress.syncQueueIdle(false);
    await tester.pump();
    expect(calls, isEmpty);
  });
}
