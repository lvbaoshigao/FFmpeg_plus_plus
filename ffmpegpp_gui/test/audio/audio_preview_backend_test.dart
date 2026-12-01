import 'package:ffmpegpp_gui/services/audio/audio_preview_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

class _Player extends Fake implements AudioPlayer {}

void main() {
  test(
    'factory stays lazy and initializes Linux once before creating players',
    () {
      final calls = <String>[];
      final player = _Player();
      final factory = AudioPreviewBackend.createPlayerFactory(
        isLinux: true,
        initializeLinux: () => calls.add('initialize'),
        createPlayer: () {
          calls.add('player');
          return player;
        },
      );

      expect(calls, isEmpty);
      expect(factory(), same(player));
      expect(factory(), same(player));
      expect(calls, ['initialize', 'player', 'player']);
    },
  );

  test('other platforms never initialize the Linux backend', () {
    final player = _Player();
    final factory = AudioPreviewBackend.createPlayerFactory(
      isLinux: false,
      initializeLinux: () => fail('Linux backend initialized'),
      createPlayer: () => player,
    );

    expect(factory(), same(player));
    expect(factory(), same(player));
  });

  test(
    'media_kit missing-library failure becomes a path-free retryable value',
    () {
      var initializations = 0;
      var players = 0;
      final player = _Player();
      final factory = AudioPreviewBackend.createPlayerFactory(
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
          players++;
          return player;
        },
      );

      expect(
        factory,
        throwsA(
          isA<AudioPreviewMpvUnavailable>().having(
            (error) => error.toString(),
            'safe message',
            AudioPreviewMpvUnavailable.message,
          ),
        ),
      );
      expect(players, 0);
      expect(initializations, 1);
      expect(factory(), same(player));
      expect(factory(), same(player));
      expect(initializations, 2);
      expect(players, 2);
      expect(
        AudioPreviewMpvUnavailable.message,
        contains('sudo apt install libmpv2'),
      );
      expect(
        AudioPreviewMpvUnavailable.message,
        contains('sudo apt install libmpv1'),
      );
      expect(
        AudioPreviewMpvUnavailable.message,
        contains('core FFmpeg backend'),
      );
      expect(
        AudioPreviewMpvUnavailable.message,
        isNot(contains('/home/private')),
      );
    },
  );

  for (final library in [
    'libmpv.so',
    'libmpv.so.1',
    'libmpv.so.2',
    '/home/private/libmpv.so.2',
  ]) {
    test('unloadable $library becomes the same safe failure', () {
      final factory = AudioPreviewBackend.createPlayerFactory(
        isLinux: true,
        initializeLinux: () => throw ArgumentError(
          "Failed to load dynamic library '$library': missing dependency",
        ),
        createPlayer: () => fail('Created player without libmpv'),
      );

      expect(factory, throwsA(isA<AudioPreviewMpvUnavailable>()));
    });
  }

  test('unrelated initialization failures are not reported as missing mpv', () {
    for (final error in [
      StateError('mpv audio output failed for /home/private/input.mp4'),
      Exception('Cannot find libmpv in /home/private/input.mp4'),
      ArgumentError(
        "Failed to load dynamic library '/home/private/libpulse.so': unavailable",
      ),
      ArgumentError(
        "Failed to load dynamic library '/home/private/libmpv.so.mp3': invalid file",
      ),
      ArgumentError(
        "Failed to load dynamic library '/home/private/notlibmpv.so.2': invalid file",
      ),
    ]) {
      final factory = AudioPreviewBackend.createPlayerFactory(
        isLinux: true,
        initializeLinux: () => throw error,
        createPlayer: () => fail('Created player after initialization failed'),
      );

      expect(factory, throwsA(same(error)));
    }
  });

  test(
    'player errors after initialization are not classified as library errors',
    () {
      final error = Exception('Cannot find libmpv at the usual places.');
      final factory = AudioPreviewBackend.createPlayerFactory(
        isLinux: true,
        initializeLinux: () {},
        createPlayer: () => throw error,
      );

      expect(factory, throwsA(same(error)));
    },
  );
}
