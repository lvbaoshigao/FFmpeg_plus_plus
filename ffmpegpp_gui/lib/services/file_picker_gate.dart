/// Serializes access to the application's native file picker.
///
/// A second request is ignored rather than queued: a tap made while another
/// picker is active must not open another dialog after the first one closes.
abstract final class FilePickerGate {
  static bool _busy = false;

  /// Returns null when another picker operation is still in progress.
  ///
  /// Acquire synchronously, before calling [operation] or reaching any await.
  /// Keep ownership until it settles even if the originating page is disposed.
  /// Callers handle errors and discard results whose destination has expired.
  static Future<T?> run<T>(Future<T> Function() operation) async {
    if (_busy) return null;
    _busy = true;
    try {
      return await operation();
    } finally {
      _busy = false;
    }
  }
}
