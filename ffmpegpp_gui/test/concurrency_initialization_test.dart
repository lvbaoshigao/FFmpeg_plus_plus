import 'dart:async';

import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:flutter_test/flutter_test.dart';

class _Config extends ConfigService {
  final loadGate = Completer<void>();
  final historyGate = Completer<List<Map<String, dynamic>>>();
  final historyStarted = Completer<void>();
  int loads = 0;
  int histories = 0;

  @override
  Future<void> load() {
    loads++;
    return loadGate.future;
  }

  @override
  Future<List<Map<String, dynamic>>> loadTaskHistory() {
    histories++;
    if (!historyStarted.isCompleted) historyStarted.complete();
    return historyGate.future;
  }
}

class _Process extends NativeProcessManager {
  int starts = 0;
  final readyStarted = Completer<void>();
  final ready = Completer<Map<String, dynamic>>();

  @override
  Future<void> start(String serverPath) async {
    starts++;
  }

  @override
  Future<Map<String, dynamic>> waitForReady({
    Duration timeout = const Duration(seconds: 30),
  }) {
    if (!readyStarted.isCompleted) readyStarted.complete();
    return ready.future;
  }
}

class _State extends AppState {
  final memory = _Config();
  final process = _Process();

  @override
  ConfigService get configService => memory;

  @override
  NativeProcessManager get pythonProcess => process;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const deadline = Duration(seconds: 5);

  test(
    'concurrent and repeated init share one startup and history load',
    () async {
      final state = _State();
      addTearDown(state.dispose);
      final first = state.init('backend');
      final second = state.init('backend');
      expect(identical(first, second), isTrue);
      expect(state.memory.loads, 1);
      state.memory.loadGate.complete();
      state.memory.historyGate.complete([]);
      state.process.ready.complete({'type': 'error'});
      await Future.wait([first, second]).timeout(deadline);
      await state.init('backend');
      expect(state.memory.histories, 1);
      expect(state.process.starts, 1);
      expect(state.initialized, isTrue);
    },
  );

  test('dispose during config load prevents late backend startup', () async {
    final state = _State();
    final starting = state.init('backend');
    state.dispose();
    state.memory.loadGate.complete();
    state.memory.historyGate.complete([]);
    state.process.ready.complete({'type': 'error'});
    await starting.timeout(deadline);
    expect(state.process.starts, 0);
    expect(state.memory.histories, 0);
    expect(state.configLoaded, isFalse);
    await state.init('backend');
    expect(state.memory.loads, 1);
  });

  test(
    'dispose during history load prevents restoration and startup',
    () async {
      final state = _State();
      state.memory.loadGate.complete();
      final starting = state.init('backend');
      await state.memory.historyStarted.future.timeout(deadline);
      state.dispose();
      state.memory.historyGate.complete([
        {'id': 'late-task', 'filename': 'late.mp4'},
      ]);
      state.process.ready.complete({'type': 'error'});
      await starting.timeout(deadline);
      expect(state.tasks, isEmpty);
      expect(state.process.starts, 0);
    },
  );

  test(
    'dispose while waiting for ready cannot finish a live initialization',
    () async {
      final state = _State();
      state.memory.loadGate.complete();
      state.memory.historyGate.complete([]);
      final starting = state.init('backend');
      await state.process.readyStarted.future.timeout(deadline);
      state.dispose();
      state.process.ready.complete({'type': 'ready'});
      await starting.timeout(deadline);
      expect(state.initialized, isFalse);
      expect(state.envOk, isFalse);
      expect(state.mcpRunning, isFalse);
    },
  );
}
