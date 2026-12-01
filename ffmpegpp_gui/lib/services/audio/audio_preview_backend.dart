import 'dart:io';

import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

/// A safe failure value for the optional Linux audio preview runtime.
/// It deliberately carries no plugin exception, path, or stack trace.
final class AudioPreviewMpvUnavailable implements Exception {
  const AudioPreviewMpvUnavailable();

  static const message =
      'Audio preview could not load the optional mpv runtime. '
      'On Debian/Ubuntu, run "sudo apt install libmpv2" '
      '(older distributions: "sudo apt install libmpv1"), then retry. '
      'The core FFmpeg backend is still available.';

  @override
  String toString() => message;
}

/// The Linux backend is registered before just_audio creates its first player.
/// Other platforms keep just_audio's existing implementation.
class AudioPreviewBackend {
  static final _createPlayer = createPlayerFactory(
    isLinux: Platform.isLinux,
    initializeLinux: _initializeLinux,
    createPlayer: AudioPlayer.new,
  );

  static AudioPlayer createPlayer() => _createPlayer();

  /// Building a factory never initializes a backend. Successful initialization
  /// is shared by its players; failed initialization can be retried.
  static AudioPlayer Function() createPlayerFactory({
    required bool isLinux,
    required void Function() initializeLinux,
    required AudioPlayer Function() createPlayer,
  }) {
    var initialized = false;
    return () {
      if (isLinux && !initialized) {
        try {
          initializeLinux();
        } catch (error) {
          if (_isMpvLoadFailure(error)) {
            throw const AudioPreviewMpvUnavailable();
          }
          rethrow;
        }
        initialized = true;
      }
      return createPlayer();
    };
  }

  static void _initializeLinux() {
    JustAudioMediaKit.bufferSize = 2 * 1024 * 1024;
    JustAudioMediaKit.protocolWhitelist = const ['file'];
    JustAudioMediaKit.prefetchPlaylist = false;
    JustAudioMediaKit.pitch = false;
    JustAudioMediaKit.title = 'FFmpeg++ Audio Preview';
    // media_kit actually opens libmpv here, including the .so.2/.so.1 fallbacks.
    // Keep this inside the session's guarded, on-demand player creation path.
    JustAudioMediaKit.ensureInitialized(linux: true, windows: false);
  }

  static bool _isMpvLoadFailure(Object error) {
    // media_kit emits this after every supported Linux library fails to open.
    if (error is Exception &&
        error.toString().startsWith(
          'Exception: Cannot find libmpv at the usual places.',
        )) {
      return true;
    }
    // Dart FFI uses ArgumentError for dlopen failures, including incompatible
    // libraries or missing dependencies. Match the attempted library, never an
    // arbitrary mention of mpv in an audio filename or another error message.
    if (error is ArgumentError && error.message is String) {
      return RegExp(
        r"^Failed to load dynamic library '(?:[^']*/)?libmpv\.so(?:\.[12])?':",
      ).hasMatch(error.message as String);
    }
    return false;
  }
}
