import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/services/task_process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

class _Process implements Process {
  final out = StreamController<List<int>>();
  final err = StreamController<List<int>>();
  final exited = Completer<int>();
  ProcessSignal? signal;
  @override
  int get pid => 123;
  @override
  Future<int> get exitCode => exited.future;
  @override
  Stream<List<int>> get stdout => out.stream;
  @override
  Stream<List<int>> get stderr => err.stream;
  @override
  IOSink get stdin => throw UnsupportedError('not used');
  void finish(int code) {
    if (!exited.isCompleted) exited.complete(code);
    unawaited(out.close());
    unawaited(err.close());
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    this.signal = signal;
    finish(signal == ProcessSignal.sigkill ? -9 : -15);
    return true;
  }
}

void main() {
  test(
    'a resource stop reaps its process without cancelling its task identity',
    () async {
      final process = _Process();
      final retry = _Process();
      final ready = Completer<void>();
      var starts = 0;
      final runner = TaskProcessRunner(
        windows: true,
        starter: (_, _) async {
          if (starts++ == 0) {
            ready.complete();
            return process;
          }
          retry.finish(0);
          return retry;
        },
      );
      final run = runner.createRun();
      final executing = run.run('ffmpeg', ['input', 'output']);
      await ready.future.timeout(const Duration(seconds: 5));
      run.requestStop();
      run.requestStop(); // The termination request is idempotent.
      final result = await executing.timeout(const Duration(seconds: 5));
      expect(process.signal, ProcessSignal.sigterm);
      expect(result.exitCode, -15);
      expect(run.isCancelled, isFalse);
      expect(run.isActive, isFalse);
      run.throwIfCancelled();
      final retryResult = await run.run('ffmpeg', const ['retry']);
      expect(retryResult.exitCode, 0);
      expect(run.isCancelled, isFalse);
    },
  );

  test('user cancellation stays terminal after a resource stop', () async {
    final process = _Process();
    final ready = Completer<void>();
    final run = TaskProcessRunner(
      windows: true,
      starter: (_, _) async {
        ready.complete();
        return process;
      },
    ).createRun();
    final executing = run.run('ffmpeg', const []);
    await ready.future.timeout(const Duration(seconds: 5));
    run.requestStop();
    run.cancel();
    await expectLater(executing, throwsA(isA<TaskProcessCancelled>()));
    expect(run.isCancelled, isTrue);
  });
}
