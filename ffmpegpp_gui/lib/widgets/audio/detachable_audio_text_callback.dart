import 'package:flutter/foundation.dart';

/// A TextField callback that can release its editor independently of the field.
/// Flutter retains one closed TextInputConnection for focus restoration; its
/// client must not keep an already-disposed audio editor and page alive.
class DetachableAudioTextCallback {
  DetachableAudioTextCallback(ValueChanged<String> callback)
    : _callback = callback;

  ValueChanged<String>? _callback;

  void call(String value) => _callback?.call(value);

  void detach() {
    _callback = null;
  }
}
