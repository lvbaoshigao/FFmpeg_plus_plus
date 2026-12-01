import 'dart:io';

import 'package:ffmpegpp_gui/services/audio/audio_preview_session.dart';
import 'package:flutter_test/flutter_test.dart';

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
      expect(session.error, isNotNull);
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
    player.playback.completeError(StateError('play failed'));
    await Future<void>.delayed(Duration.zero);
    await session.stop();
    expect(session.error, isNotNull);
    expect(player.disposals, 1);
  });
}
