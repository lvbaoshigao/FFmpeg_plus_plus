import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:io' as io show pid;

/// A single, host-owned preview process. Never invokes a shell.
///
/// Both pipes are drained concurrently, but only the first [maxOutputBytes]
/// bytes of each are retained. Cancellation also covers the Process.start race.
class BoundedPreviewProcess {
  BoundedPreviewProcess({
    this.timeout = const Duration(seconds: 30),
    this.maxOutputBytes = 64 * 1024,
    this.linuxGuardExecutable,
  }) : assert(maxOutputBytes >= 0);

  final Duration timeout;
  final int maxOutputBytes;

  /// Optional test injection. Production uses the Linux runner guard; Flutter
  /// test engines and standalone Dart processes never recursively launch it.
  final String? linuxGuardExecutable;
  bool _guarded = false;
  Process? _process;
  Future<PreviewProcessResult>? _completion;
  bool _cancelled = false;
  bool _timedOut = false;
  bool _exited = false;
  Timer? _killTimer;

  int? get pid => _process?.pid;

  Future<PreviewProcessResult> run(String executable, List<String> arguments) {
    if (_completion != null) {
      throw StateError('Preview process already started');
    }
    return _completion = _run(executable, arguments);
  }

  Future<PreviewProcessResult> _run(
    String executable,
    List<String> arguments,
  ) async {
    if (_cancelled) return const PreviewProcessResult.cancelled();
    final guard = _linuxGuard;
    _guarded = guard != null;
    final process = await Process.start(
      guard ?? executable,
      guard == null
          ? arguments
          : [
              '--ffmpegpp-preview-child',
              io.pid.toString(),
              _absoluteExecutable(executable),
              ...arguments,
            ],
      runInShell: false,
    );
    _process = process;
    // FFmpeg must not inherit an interactive input stream.
    unawaited(process.stdin.close().catchError((Object _) {}));
    final out = _PreviewPipe(process.stdout, maxOutputBytes);
    final err = _PreviewPipe(process.stderr, maxOutputBytes);
    final timer = Timer(timeout, () {
      _timedOut = true;
      _terminate();
    });
    if (_cancelled) _terminate();
    try {
      final exitCode = await process.exitCode;
      _exited = true;
      if (_guarded) Process.killPid(-process.pid, ProcessSignal.sigkill);
      _killTimer?.cancel();
      // A pipe must not keep a removed editor alive after the process exits.
      await Future.wait([out.finish(), err.finish()]);
      return PreviewProcessResult(
        exitCode: exitCode,
        stdout: out.text,
        stderr: err.text,
        stdoutBytes: out.totalBytes,
        stderrBytes: err.totalBytes,
        cancelled: _cancelled,
        timedOut: _timedOut,
      );
    } finally {
      timer.cancel();
      _killTimer?.cancel();
      _process = null;
      await out.close();
      await err.close();
    }
  }

  String? get _linuxGuard {
    if (!Platform.isLinux) return null;
    if (linuxGuardExecutable != null) return linuxGuardExecutable;
    final self = Platform.resolvedExecutable;
    return self.split(Platform.pathSeparator).last == 'ffmpegpp_gui'
        ? self
        : null;
  }

  String _absoluteExecutable(String executable) {
    if (executable.contains(Platform.pathSeparator)) {
      return File(executable).absolute.path;
    }
    for (final directory in (Platform.environment['PATH'] ?? '').split(':')) {
      if (directory.isEmpty) continue;
      final candidate = File('$directory/$executable');
      if (candidate.existsSync()) return candidate.absolute.path;
    }
    throw ProcessException(
      executable,
      const [],
      'Preview executable not found',
    );
  }

  void _terminate() {
    final process = _process;
    if (process == null || _exited) return;
    if (!_guarded || !Process.killPid(-process.pid)) process.kill();
    _killTimer ??= Timer(const Duration(milliseconds: 250), () {
      if (_guarded) Process.killPid(-process.pid, ProcessSignal.sigkill);
      if (!_exited) process.kill(ProcessSignal.sigkill);
    });
  }

  /// Completes after the child has exited and both pipe listeners are removed.
  Future<void> cancel() async {
    _cancelled = true;
    _terminate();
    try {
      await _completion;
    } catch (_) {
      // The caller of run() receives spawn/IO failures. Cleanup never leaks one.
    }
  }
}

class PreviewProcessResult {
  const PreviewProcessResult({
    required this.exitCode,
    this.stdout = '',
    this.stderr = '',
    this.stdoutBytes = 0,
    this.stderrBytes = 0,
    this.cancelled = false,
    this.timedOut = false,
  });

  const PreviewProcessResult.cancelled() : this(exitCode: -1, cancelled: true);

  final int exitCode;
  final String stdout;
  final String stderr;
  final int stdoutBytes;
  final int stderrBytes;
  final bool cancelled;
  final bool timedOut;

  bool get succeeded => exitCode == 0 && !cancelled && !timedOut;
}

class _PreviewPipe {
  _PreviewPipe(Stream<List<int>> stream, this.limit) {
    _subscription = stream.listen(
      (bytes) {
        totalBytes += bytes.length;
        final remaining = limit - _bytes.length;
        if (remaining > 0) {
          _bytes.addAll(bytes.take(remaining));
        }
      },
      onError: (Object error) {
        if (!_done.isCompleted) _done.complete();
      },
      onDone: () {
        if (!_done.isCompleted) _done.complete();
      },
    );
  }

  final int limit;
  final List<int> _bytes = [];
  final _done = Completer<void>();
  late final StreamSubscription<List<int>> _subscription;
  int totalBytes = 0;

  String get text => utf8.decode(_bytes, allowMalformed: true);

  Future<void> finish() async {
    await _done.future.timeout(
      const Duration(milliseconds: 250),
      onTimeout: () {},
    );
    await close();
  }

  Future<void> close() => _subscription.cancel();
}
