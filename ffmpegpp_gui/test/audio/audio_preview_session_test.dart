import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/services/audio/audio_preview_backend.dart';
import 'package:ffmpegpp_gui/services/audio/audio_preview_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'preview_fakes.dart';

void main() {
  late Directory directory;
  late File input;
  late PreviewPlayerFake player;
  late PreviewProcessFake process;
  late AudioPreviewSession session;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('fpp_audio_test_');
    input = File('${directory.path}/input.mp4')..writeAsBytesSync([0]);
    player = PreviewPlayerFake();
    process = PreviewProcessFake();
    session = AudioPreviewSession(
      createPlayer: () => player,
      createProcess: () => process,
      resolveFfmpeg: () => 'test-ffmpeg',
    );
  });

  tearDown(() async {
    await session.close();
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test(
    'session construction and cancelled extraction never initialize mpv',
    () async {
      await session.close();
      var initializations = 0;
      var playerCreations = 0;
      var processCreations = 0;
      final invalidProcess = PreviewProcessFake();
      session = AudioPreviewSession(
        createPlayer: AudioPreviewBackend.createPlayerFactory(
          isLinux: true,
          initializeLinux: () => initializations++,
          createPlayer: () {
            playerCreations++;
            return player;
          },
        ),
        createProcess: () => processCreations++ == 0 ? invalidProcess : process,
        resolveFfmpeg: () => 'test-ffmpeg',
      );
      expect(initializations, 0);
      expect(playerCreations, 0);

      await session.start(inputPath: input.path, start: 0, end: 0);
      expect(initializations, 0);
      process.hold = true;
      final start = session.start(inputPath: input.path, start: 0, end: 10);
      await process.started.future;
      expect(initializations, 0);
      expect(playerCreations, 0);
      await session.stop();
      await start;
      expect(initializations, 0);
      expect(playerCreations, 0);
      expect(File(process.arguments.last).parent.existsSync(), isFalse);
    },
  );

  test(
    'missing mpv is safe, cleans extraction, and permits a successful retry',
    () async {
      await session.close();
      var initializations = 0;
      var playerCreations = 0;
      var processCreations = 0;
      final retryProcess = PreviewProcessFake();
      session = AudioPreviewSession(
        createPlayer: AudioPreviewBackend.createPlayerFactory(
          isLinux: true,
          initializeLinux: () {
            initializations++;
            if (initializations == 1) {
              throw Exception(
                'Cannot find libmpv at the usual places. '
                'Private diagnostics: /home/private/libmpv.so.2',
              );
            }
          },
          createPlayer: () {
            playerCreations++;
            return player;
          },
        ),
        createProcess: () => processCreations++ == 0 ? process : retryProcess,
        resolveFfmpeg: () => 'test-ffmpeg',
      );

      await session.start(inputPath: input.path, start: 0, end: 10);
      final failedOutput = File(process.arguments.last);
      expect(session.error, AudioPreviewMpvUnavailable.message);
      expect(session.error, isNot(contains('/home/private')));
      expect(session.isExtracting, isFalse);
      expect(session.isPlaying, isFalse);
      expect(initializations, 1);
      expect(playerCreations, 0);
      expect(player.disposals, 0);
      expect(process.cancellations, 1);
      expect(failedOutput.parent.existsSync(), isFalse);

      await session.start(inputPath: input.path, start: 0, end: 10);
      expect(initializations, 2);
      expect(playerCreations, 1);
      expect(session.error, isNull);
      expect(session.isPlaying, isTrue);
      expect(player.playCalls, 1);
      expect(player.loadedPath, isNot(failedOutput.path));
      expect(File(player.loadedPath!).existsSync(), isTrue);
      await session.stop();
      expect(player.disposals, 1);
      expect(retryProcess.cancellations, 1);
      expect(File(player.loadedPath!).parent.existsSync(), isFalse);
    },
  );

  test(
    'unknown initialization errors remain generic and discard private paths',
    () async {
      await session.close();
      session = AudioPreviewSession(
        createPlayer: AudioPreviewBackend.createPlayerFactory(
          isLinux: true,
          initializeLinux: () => throw StateError(
            'mpv audio output failed for /home/private/input.mp4',
          ),
          createPlayer: () => player,
        ),
        createProcess: () => process,
        resolveFfmpeg: () => 'test-ffmpeg',
      );

      await session.start(inputPath: input.path, start: 0, end: 10);
      expect(
        session.error,
        'Audio preview failed. Check the audio backend and input file.',
      );
      expect(session.error, isNot(contains('/home/private')));
      expect(session.error, isNot(contains('sudo apt')));
      expect(process.cancellations, 1);
      expect(File(process.arguments.last).parent.existsSync(), isFalse);
      expect(player.loadedPath, isNull);
    },
  );

  test(
    'bounds extraction duration and bytes, owns and deletes unique output',
    () async {
      await session.start(inputPath: input.path, start: 2, end: 3600);
      expect(session.isPlaying, isTrue);
      expect(player.playCalls, 1);
      expect(process.arguments[process.arguments.indexOf('-t') + 1], '30.0');
      expect(
        process.arguments[process.arguments.indexOf('-fs') + 1],
        '8388608',
      );
      expect(
        process.arguments,
        containsAll(['-nostdin', '-protocol_whitelist', 'file,pipe']),
      );
      final output = File(player.loadedPath!);
      expect(output.existsSync(), isTrue);
      await session.stop();
      expect(player.disposals, 1);
      expect(output.parent.existsSync(), isFalse);
    },
  );

  test('stop during extraction cancels before constructing player', () async {
    process.hold = true;
    final start = session.start(inputPath: input.path, start: 0, end: 10);
    await process.started.future;
    final output = File(process.arguments.last);
    await session.stop();
    await start;
    expect(process.cancellations, 1);
    expect(player.playCalls, 0);
    expect(player.loadedPath, isNull);
    expect(output.parent.existsSync(), isFalse);
    expect(session.error, isNull);
  });

  test('close during pending load ignores late completion', () async {
    player.holdLoad = true;
    final start = session.start(inputPath: input.path, start: 0, end: 10);
    while (player.loadedPath == null) {
      await Future<void>.delayed(Duration.zero);
    }
    await session.close();
    player.loading.complete();
    await start;
    expect(player.playCalls, 0);
    expect(player.disposals, 1);
  });

  test(
    'load and disposal failures are contained with no retained exception',
    () async {
      player.failLoad = true;
      player.failDispose = true;
      await session.start(inputPath: input.path, start: 0, end: 10);
      expect(
        session.error,
        'Audio preview failed. Check the audio backend and input file.',
      );
      expect(session.isExtracting, isFalse);
      expect(session.isPlaying, isFalse);
      expect(player.disposals, 1);
      expect(File(player.loadedPath!).parent.existsSync(), isFalse);
    },
  );

  test('empty successful extraction is rejected and cleaned', () async {
    process.empty = true;
    await session.start(inputPath: input.path, start: 0, end: 10);
    expect(session.error, isNotNull);
    expect(player.loadedPath, isNull);
    expect(
      Directory(File(process.arguments.last).parent.path).existsSync(),
      isFalse,
    );
  });

  test('invalid ranges and remote inputs never start FFmpeg', () async {
    await session.start(
      inputPath: 'https://example.invalid/audio',
      start: 0,
      end: 10,
    );
    expect(process.arguments, isEmpty);
    expect(session.error, isNotNull);
    await session.start(inputPath: input.path, start: double.nan, end: 10);
    expect(process.arguments, isEmpty);
  });

  test(
    'immediate desktop play acknowledgement does not stop playback',
    () async {
      player.acknowledgePlayImmediately = true;
      await session.start(inputPath: input.path, start: 0, end: 10);
      await Future<void>.delayed(Duration.zero);
      expect(session.isPlaying, isTrue);
      expect(player.disposals, 0);
      player.finish();
      await Future<void>.delayed(Duration.zero);
      await session.stop();
      expect(session.isPlaying, isFalse);
      expect(player.disposals, 1);
    },
  );

  test('play future errors are observed and release the player', () async {
    await session.start(inputPath: input.path, start: 0, end: 10);
    player.playback.completeError(
      StateError('mpv playback failed for /home/private/input.mp4'),
    );
    await Future<void>.delayed(Duration.zero);
    await session.stop();
    expect(
      session.error,
      'Audio preview failed. Check the audio backend and input file.',
    );
    expect(session.error, isNot(contains('/home/private')));
    expect(session.error, isNot(contains('sudo apt')));
    expect(player.disposals, 1);
  });

  test(
    'error data after play acknowledgement cleans once and stays path-free',
    () async {
      player.acknowledgePlayImmediately = true;
      await session.start(inputPath: input.path, start: 0, end: 10);
      final output = File(player.loadedPath!);
      expect(session.isPlaying, isTrue);
      expect(player.errors.hasListener, isTrue);
      expect(player.states.hasListener, isTrue);

      final failed = Completer<void>();
      session.addListener(() {
        if (session.error != null && !failed.isCompleted) failed.complete();
      });
      // just_audio 0.10 sends PlayerException as ordinary errorStream data,
      // even when the desktop play() future has already acknowledged playback.
      player.errors.add(
        PlayerException(1, 'mpv decoder failed for /home/private/input.mp4', 0),
      );
      player.errors.add(PlayerException(2, 'duplicate backend failure', 0));
      player.states.add(PlayerState(true, ProcessingState.completed));
      await failed.future.timeout(const Duration(seconds: 1));
      expect(
        session.error,
        'Audio preview failed. Check the audio backend and input file.',
      );
      expect(session.error, isNot(contains('/home/private')));
      expect(session.error, isNot(contains('sudo apt')));
      expect(session.isExtracting, isFalse);
      expect(session.isPlaying, isFalse);

      // Await the cleanup already started by the error, then repeat both public
      // cleanup operations to catch duplicate finishing and retained listeners.
      await session.stop();
      await session.stop();
      await session.close();
      expect(player.disposals, 1);
      expect(process.cancellations, 1);
      expect(player.stateListenerOnDispose, isFalse);
      expect(player.errorListenerOnDispose, isFalse);
      expect(player.states.hasListener, isFalse);
      expect(player.errors.hasListener, isFalse);
      expect(player.errors.isClosed, isTrue);
      expect(output.parent.existsSync(), isFalse);
    },
  );

  for (final closeSession in [false, true]) {
    test(
      '${closeSession ? 'dispose' : 'stop'} cancels queued playback error data',
      () async {
        player.acknowledgePlayImmediately = true;
        await session.start(inputPath: input.path, start: 0, end: 10);
        final output = File(player.loadedPath!);
        player.errors.add(PlayerException(1, 'late playback failure', 0));
        if (closeSession) {
          await session.close();
        } else {
          await session.stop();
        }
        expect(session.error, isNull);
        expect(session.isExtracting, isFalse);
        expect(session.isPlaying, isFalse);
        expect(player.disposals, 1);
        expect(process.cancellations, 1);
        expect(player.stateListenerOnDispose, isFalse);
        expect(player.errorListenerOnDispose, isFalse);
        expect(player.states.hasListener, isFalse);
        expect(player.errors.hasListener, isFalse);
        expect(output.parent.existsSync(), isFalse);
      },
    );
  }

  test(
    'player state stream errors stay generic and release all preview resources',
    () async {
      await session.start(inputPath: input.path, start: 0, end: 10);
      player.states.addError(
        StateError('mpv decoder failed for /home/private/input.mp4'),
      );
      await Future<void>.delayed(Duration.zero);
      await session.stop();
      expect(
        session.error,
        'Audio preview failed. Check the audio backend and input file.',
      );
      expect(session.error, isNot(contains('/home/private')));
      expect(session.error, isNot(contains('sudo apt')));
      expect(player.disposals, 1);
      expect(process.cancellations, 1);
      expect(File(player.loadedPath!).parent.existsSync(), isFalse);
    },
  );
}
