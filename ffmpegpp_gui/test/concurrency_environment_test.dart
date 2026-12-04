import 'dart:async';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/backend_client.dart';
import 'package:flutter_test/flutter_test.dart';

class _Backend extends Fake implements BackendClient {
  final checks = <Completer<Map<String, dynamic>>>[];
  final started = <Completer<void>>[Completer<void>(), Completer<void>()];

  @override
  Future<void> setPaths({
    String ffmpeg = '',
    String ffprobe = '',
    String? tempDir,
  }) async {}

  @override
  Future<Map<String, dynamic>> checkEnv() {
    final check = Completer<Map<String, dynamic>>();
    checks.add(check);
    started[checks.length - 1].complete();
    return check.future;
  }

  @override
  void dispose() {}
}

class _State extends AppState {
  final controlledBackend = _Backend();
  @override
  BackendClient get backend => controlledBackend;
}

Map<String, dynamic> _environment(String version) => {
  'success': true,
  'data': {
    'all_ok': true,
    'ffmpeg': {'version': version},
  },
};

void main() {
  const deadline = Duration(seconds: 5);

  test(
    'an older environment reply cannot overwrite the latest check',
    () async {
      final state = _State();
      addTearDown(state.dispose);
      final first = state.recheckEnv();
      await state.controlledBackend.started[0].future.timeout(deadline);
      final second = state.recheckEnv();
      await state.controlledBackend.started[1].future.timeout(deadline);
      state.controlledBackend.checks[1].complete(_environment('new'));
      await second;
      state.controlledBackend.checks[0].complete({'success': false});
      await first;
      expect(state.envOk, isTrue);
      expect(state.ffmpegVersion, 'new');
    },
  );

  test('a disposed state ignores its pending environment result', () async {
    final state = _State();
    final checking = state.recheckEnv();
    await state.controlledBackend.started[0].future.timeout(deadline);
    state.dispose();
    state.controlledBackend.checks[0].complete(_environment('late'));
    await checking;
    expect(state.envOk, isFalse);
    expect(state.ffmpegVersion, isEmpty);
  });

  test(
    'a pending pause signal cannot notify or mutate a disposed state',
    () async {
      final state = _State();
      final signal = Completer<bool>();
      state.pauseSignalForTest = (_, _) => signal.future;
      state.addTaskForTest(
        TaskInfo(
          id: 'pause',
          videoId: 'source',
          filename: 'source.mp4',
          inputPath: 'source.mp4',
          outputPath: 'output.mp4',
          config: TranscodeConfig(),
          status: TaskStatus.processing,
        ),
      );
      final pausing = state.pauseTask('pause');
      state.dispose();
      signal.complete(true);
      expect(await pausing, isFalse);
      expect(state.tasks.single.status, TaskStatus.processing);
    },
  );
}
