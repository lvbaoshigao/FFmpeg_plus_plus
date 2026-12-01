// Opt-in real Linux bundle entrypoint; no fake player or method-channel mocks.
// Build in an isolated staging tree with flutter build linux --debug
// --no-pub --target=test/audio/linux_audio_smoke.dart, then run under Xvfb
// with a real PulseAudio server (a null sink is sufficient in CI).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:ffmpegpp_gui/services/audio/audio_preview_backend.dart';
import 'package:ffmpegpp_gui/services/audio/audio_preview_session.dart';
import 'package:ffmpegpp_gui/services/preview/bounded_preview_process.dart';
import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final errors = <String>[];
  FlutterError.onError = (details) {
    errors.add(details.exceptionAsString());
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    errors.add(error.toString());
    return true;
  };
  runApp(const SizedBox.shrink());
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(_verify(errors));
  });
}

Future<void> _verify(List<String> errors) async {
  final fixture = Directory.systemTemp.createTempSync('fpp_real_audio_');
  final input = File('${fixture.path}/tone.m4a');
  AudioPreviewSession? active;
  try {
    final generation = await BoundedPreviewProcess().run('/usr/bin/ffmpeg', [
      '-nostdin',
      '-hide_banner',
      '-loglevel',
      'error',
      '-y',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:sample_rate=48000',
      '-t',
      '4',
      '-c:a',
      'aac',
      input.path,
    ]);
    if (!generation.succeeded) {
      throw StateError('fixture: ${generation.stderr}');
    }
    final positions = <int>[];
    final durations = <int>[];
    for (var cycle = 0; cycle < 3; cycle++) {
      late AudioPlayer player;
      active = AudioPreviewSession(
        createPlayer: () {
          return player = AudioPreviewBackend.createPlayer();
        },
      );
      await active
          .start(inputPath: input.path, start: 0, end: 4)
          .timeout(const Duration(seconds: 20));
      if (active.error != null || !active.isPlaying) {
        throw StateError(active.error ?? 'playback did not start');
      }
      final position = await player.positionStream
          .firstWhere((value) => value >= const Duration(milliseconds: 250))
          .timeout(const Duration(seconds: 10));
      positions.add(position.inMilliseconds);
      durations.add(player.duration?.inMilliseconds ?? 0);
      await active.stop().timeout(const Duration(seconds: 10));
      if (active.isPlaying || active.isExtracting) {
        throw StateError('stop failed');
      }
      await active.close().timeout(const Duration(seconds: 10));
      active = null;
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (errors.isNotEmpty) throw StateError(errors.join(' | '));
    stdout.writeln(
      jsonEncode({
        'result': 'passed',
        'platform': Platform.operatingSystemVersion,
        'cycles': 3,
        'loaded_duration_ms': durations,
        'played_position_ms': positions,
        'operations': [
          'real FFmpeg extraction',
          'load',
          'play',
          'stop',
          'dispose',
        ],
        'missing_plugin_exceptions': 0,
      }),
    );
    fixture.deleteSync(recursive: true);
    exit(0);
  } catch (error, stack) {
    stderr.writeln('REAL_AUDIO_SMOKE_FAILED: $error\n$stack');
    await active?.close();
    if (fixture.existsSync()) fixture.deleteSync(recursive: true);
    exit(1);
  }
}
