import 'dart:async';

/// Serializes storage operations while retaining only the latest waiting write
/// for a key. Every coalesced caller completes after that snapshot is written.
/// An unkeyed operation is an ordering barrier (for example delete or clear).
class CoalescingWriteQueue {
  CoalescingWriteQueue({this.maxPending = 8});

  final int maxPending;
  Future<void> _tail = Future<void>.value();
  final Map<String, Object> _waiting = {};
  int _pendingCount = 0;

  Future<T> enqueue<T>(Future<T> Function() operation, {String? key}) {
    if (key == null) {
      _waiting.clear();
    } else {
      final waiting = _waiting[key];
      if (waiting is _QueuedWrite<T>) {
        waiting.operation = operation;
        return waiting.completer.future;
      }
    }
    if (_pendingCount >= maxPending) {
      return Future<T>.error(StateError('Storage write queue is full.'));
    }
    final pending = _QueuedWrite<T>(operation);
    _pendingCount++;
    if (key != null) _waiting[key] = pending;
    // Keep this continuation separate from enqueue's context, so replacing a
    // waiting operation also releases its superseded serialized snapshot.
    _tail = _tail.then((_) => _run(pending, key));
    return pending.completer.future;
  }

  Future<void> _run<T>(_QueuedWrite<T> pending, String? key) async {
    if (key != null && identical(_waiting[key], pending)) _waiting.remove(key);
    _pendingCount--;
    final operation = pending.operation!;
    pending.operation = null;
    try {
      pending.completer.complete(await operation());
    } catch (error, stack) {
      pending.completer.completeError(error, stack);
    }
  }
}

class _QueuedWrite<T> {
  _QueuedWrite(this.operation);
  Future<T> Function()? operation;
  final completer = Completer<T>();
}
