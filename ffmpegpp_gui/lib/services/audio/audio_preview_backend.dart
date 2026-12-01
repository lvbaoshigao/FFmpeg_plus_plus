import 'dart:io';

import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

/// The Linux backend is registered before just_audio creates its first player.
/// Other platforms keep just_audio's existing implementation.
class AudioPreviewBackend {
  static bool _initialized = false;

  static AudioPlayer createPlayer() {
    if (Platform.isLinux && !_initialized) {
      JustAudioMediaKit.bufferSize = 2 * 1024 * 1024;
      JustAudioMediaKit.protocolWhitelist = const ['file'];
      JustAudioMediaKit.prefetchPlaylist = false;
      JustAudioMediaKit.pitch = false;
      JustAudioMediaKit.title = 'FFmpeg++ Audio Preview';
      // libmpv.so.1 (Ubuntu 22.04) and libmpv.so.2 are both supported.
      // A missing library throws here, inside the session's guarded start path.
      JustAudioMediaKit.ensureInitialized(linux: true, windows: false);
      _initialized = true;
    }
    return AudioPlayer();
  }
}
