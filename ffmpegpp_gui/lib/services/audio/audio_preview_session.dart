import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../ffmpeg_installer.dart';
import '../preview/bounded_preview_process.dart';
import 'audio_preview_backend.dart';

/// Owns one extraction and player, without retaining an editor or BuildContext.
class AudioPreviewSession extends ChangeNotifier {
  AudioPreviewSession({
    AudioPlayer Function()? createPlayer,
    BoundedPreviewProcess Function()? createProcess,
    String Function()? resolveFfmpeg,
  }) : _createPlayer = createPlayer ?? AudioPreviewBackend.createPlayer,
       _createProcess = createProcess ?? BoundedPreviewProcess.new,
       _resolveFfmpeg = resolveFfmpeg ?? FfmpegInstaller.resolveFfmpeg;

  static const maxPreviewSeconds = 30.0;
  static const maxPreviewBytes = 8 * 1024 * 1024;
  final AudioPlayer Function() _createPlayer;
  final BoundedPreviewProcess Function() _createProcess;
  final String Function() _resolveFfmpeg;
  _PreviewRun? _active;
  Future<void> _cleanup = Future.value();
  bool _closed = false;
  bool _extracting = false;
  bool _playing = false;
  String? _error;

  bool get isExtracting => _extracting;
  bool get isPlaying => _playing;
  String? get error => _error;

  /// Completes when playback starts; the long-lived play future belongs here.
  Future<void> start({
    required String inputPath,
    required double start,
    required double end,
  }) async {
    if (_closed) return;
    final previous = stop();
    final run = _PreviewRun(_createProcess());
    _active = run;
    _extracting = true;
    _error = null;
    notifyListeners();
    try {
      await previous;
      if (!_isCurrent(run)) return;
      if (!start.isFinite || !end.isFinite || start < 0 || end <= start) {
        throw const FormatException('Select a non-empty audio range.');
      }
      // Only local, existing input is accepted. Remote FFmpeg protocols are not
      // available to this host-owned preview path.
      if (!File(inputPath).existsSync()) {
        throw const FormatException('The preview input is unavailable.');
      }
      run.directory = Directory.systemTemp.createTempSync('ffmpegpp_audio_');
      final output = File(
        '${run.directory!.path}${Platform.pathSeparator}preview.m4a',
      );
      final result = await run.process.run(_resolveFfmpeg(), [
        '-hide_banner',
        '-loglevel',
        'error',
        '-nostdin',
        '-y',
        '-protocol_whitelist',
        'file,pipe',
        '-ss',
        start.toString(),
        '-i',
        File(inputPath).absolute.path,
        '-t',
        math.min(end - start, maxPreviewSeconds).toString(),
        '-map',
        '0:a:0',
        '-vn',
        '-sn',
        '-dn',
        '-threads',
        '1',
        '-filter_threads',
        '1',
        '-acodec',
        'aac',
        '-b:a',
        '128k',
        '-ac',
        '2',
        '-ar',
        '48000',
        '-fs',
        maxPreviewBytes.toString(),
        output.path,
      ]);
      if (!_isCurrent(run)) return;
      if (!result.succeeded ||
          !output.existsSync() ||
          output.lengthSync() == 0 ||
          output.lengthSync() > maxPreviewBytes) {
        throw FormatException(
          result.timedOut
              ? 'Audio preview extraction timed out.'
              : 'Audio preview extraction failed. Check that the file contains audio.',
        );
      }
      final player = _createPlayer();
      run.player = player;
      void onPlayerError(Object error, [StackTrace? stack]) {
        unawaited(_finish(run, failure: _safeFailureMessage(error)));
      }

      // just_audio broadcasts playback failures as errorStream data events,
      // independently of playerStateStream and an acknowledged play() future.
      run.errorSubscription = player.errorStream.listen(
        onPlayerError,
        onError: onPlayerError,
      );
      run.subscription = player.playerStateStream.listen((state) {
        if (!_isCurrent(run)) return;
        if (state.processingState == ProcessingState.completed) {
          unawaited(_finish(run));
          return;
        }
        _playing = state.playing;
        notifyListeners();
      }, onError: onPlayerError);
      await player
          .setFilePath(output.path)
          .timeout(const Duration(seconds: 15));
      if (!_isCurrent(run)) return;
      _extracting = false;
      _playing = true;
      notifyListeners();
      unawaited(_play(run));
    } catch (error) {
      if (_isCurrent(run)) {
        await _finish(run, failure: _safeFailureMessage(error));
      }
    } finally {
      // A stale request can finish after stop() or a new input has taken over.
      if (!_isCurrent(run)) await run.close();
    }
  }

  bool _isCurrent(_PreviewRun run) => !_closed && identical(_active, run);

  Future<void> _play(_PreviewRun run) async {
    try {
      // Some compatible desktop adapters acknowledge play immediately; only the
      // processing-state stream can reliably signal playback completion.
      await run.player!.play();
    } catch (error) {
      if (_isCurrent(run)) {
        await _finish(run, failure: _safeFailureMessage(error));
      }
    }
  }

  static String _safeFailureMessage(Object error) {
    // Only our path-free failure value may provide a specific user message.
    // Unknown plugin errors can contain input paths or other private details.
    return error is AudioPreviewMpvUnavailable
        ? AudioPreviewMpvUnavailable.message
        : 'Audio preview failed. Check the audio backend and input file.';
  }

  Future<void> _finish(_PreviewRun run, {String? failure}) async {
    if (!_isCurrent(run)) return;
    _active = null;
    _extracting = false;
    _playing = false;
    if (failure != null) _error = failure;
    _cleanup = run.close();
    notifyListeners();
    await _cleanup;
  }

  /// Invalidates synchronously, then reaps extraction, playback and temp files.
  Future<void> stop() {
    final run = _active;
    _active = null;
    _extracting = false;
    _playing = false;
    if (run != null) {
      final previous = _cleanup;
      _cleanup = Future.wait([previous, run.close()]).then((_) {});
    }
    if (!_closed) notifyListeners();
    return _cleanup;
  }

  Future<void> close() {
    dispose();
    return _cleanup;
  }

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    stop();
    super.dispose();
  }
}

class _PreviewRun {
  _PreviewRun(this.process);

  final BoundedPreviewProcess process;
  Directory? directory;
  AudioPlayer? player;
  StreamSubscription<PlayerState>? subscription;
  StreamSubscription<PlayerException>? errorSubscription;
  Future<void>? _closing;

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    try {
      await subscription?.cancel();
    } catch (_) {}
    subscription = null;
    try {
      await errorSubscription?.cancel();
    } catch (_) {}
    errorSubscription = null;
    await process.cancel();
    final current = player;
    player = null;
    // Stop/dispose may fail during platform initialization. Neither future is
    // allowed to become an unhandled asynchronous error after widget removal.
    try {
      await current?.stop();
    } catch (_) {}
    try {
      await current?.dispose();
    } catch (_) {}
    final temporary = directory;
    directory = null;
    try {
      if (temporary != null && temporary.existsSync()) {
        await temporary.delete(recursive: true);
      }
    } catch (_) {}
  }
}
