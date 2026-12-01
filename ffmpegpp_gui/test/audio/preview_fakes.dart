import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/services/preview/bounded_preview_process.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

class PreviewPlayerFake extends Fake implements AudioPlayer {
  final states = StreamController<PlayerState>.broadcast();
  final errors = StreamController<PlayerException>.broadcast();
  final loading = Completer<void>();
  final playback = Completer<void>();
  bool holdLoad = false;
  bool failLoad = false;
  bool failDispose = false;
  bool acknowledgePlayImmediately = false;
  int playCalls = 0;
  int disposals = 0;
  bool? stateListenerOnDispose;
  bool? errorListenerOnDispose;
  String? loadedPath;

  @override
  Stream<PlayerState> get playerStateStream => states.stream;

  @override
  Stream<PlayerException> get errorStream => errors.stream;

  @override
  Future<Duration?> setFilePath(
    String filePath, {
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) async {
    loadedPath = filePath;
    if (holdLoad) await loading.future;
    if (failLoad) throw StateError('load failed');
    return const Duration(seconds: 10);
  }

  @override
  Future<void> play() {
    playCalls++;
    states.add(PlayerState(true, ProcessingState.ready));
    return acknowledgePlayImmediately ? Future.value() : playback.future;
  }

  void finish() {
    states.add(PlayerState(true, ProcessingState.completed));
    if (!playback.isCompleted) playback.complete();
  }

  @override
  Future<void> stop() async {
    if (!playback.isCompleted) playback.complete();
  }

  @override
  Future<void> dispose() async {
    disposals++;
    if (!playback.isCompleted) playback.complete();
    stateListenerOnDispose = states.hasListener;
    errorListenerOnDispose = errors.hasListener;
    await states.close();
    await errors.close();
    if (failDispose) throw StateError('dispose failed');
  }
}

class PreviewProcessFake extends BoundedPreviewProcess {
  final started = Completer<void>();
  final completion = Completer<PreviewProcessResult>();
  bool hold = false;
  bool empty = false;
  int cancellations = 0;
  List<String> arguments = [];

  @override
  Future<PreviewProcessResult> run(
    String executable,
    List<String> arguments,
  ) async {
    this.arguments = arguments;
    if (!empty) File(arguments.last).writeAsBytesSync([1, 2, 3]);
    started.complete();
    if (hold) return completion.future;
    return const PreviewProcessResult(exitCode: 0);
  }

  @override
  Future<void> cancel() async {
    cancellations++;
    if (!completion.isCompleted) {
      completion.complete(const PreviewProcessResult.cancelled());
    }
  }
}
