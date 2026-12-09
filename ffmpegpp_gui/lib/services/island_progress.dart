import 'dart:async';

import '../models/models.dart';
import '../platform/app_platform.dart';
import 'android_platform.dart';
import 'island_presentation.dart';

/// One serialized notification stream for Xiaomi's template-5 progress card.
/// Task/scene changes refresh immediately; heartbeat changes merge for one second.
/// Finishing the queue also waits for any in-flight send before cancelling, so a
/// delayed platform reply cannot revive a stale card.
class IslandProgress {
  IslandProgress._();

  static final _sender = IslandProgressSender(
    send: (value) => AndroidPlatformBridge.islandProgress(
      filename: value.filename,
      progress: value.progress,
      taskId: value.taskId,
      scene: value.scene.name,
      title: value.title,
      primaryText: value.primaryText,
      secondaryText: value.secondaryText,
      indeterminate: value.indeterminate,
      speed: value.speed,
      remaining: value.remaining,
      queueCount: value.queueCount,
    ),
    end: AndroidPlatformBridge.islandEnd,
  );

  /// Select processing work before paused/waiting work, ignoring task history.
  static void syncTasks(Iterable<TaskInfo> tasks) {
    if (!isAndroidPlatform) return;
    _sender.syncTasks(tasks);
  }

  /// Kept for callers which have not adopted structured task snapshots.
  static void reportProgress(String filename, double progress) {
    if (!isAndroidPlatform) return;
    _sender.report(IslandPresentation.fromProgress(filename, progress));
  }

  /// Compatibility entry point, also used when the feature is disabled.
  static void syncQueueIdle(bool hasRunningTasks) {
    if (!isAndroidPlatform || hasRunningTasks) return;
    _sender.end();
  }
}

/// Owns ordering and throttling independently of the platform for deterministic
/// lifecycle tests. The native implementation still owns the fixed card id.
class IslandProgressSender {
  IslandProgressSender({
    required Future<bool?> Function(IslandPresentation) send,
    required Future<void> Function() end,
    DateTime Function()? now,
  }) : _sendProgress = send,
       _endProgress = end,
       _now = now ?? DateTime.now;

  final Future<bool?> Function(IslandPresentation) _sendProgress;
  final Future<void> Function() _endProgress;
  final DateTime Function() _now;
  static const _minInterval = Duration(seconds: 1);

  IslandPresentation? _current, _pending, _lastAttempt;
  DateTime? _lastAttemptAt;
  Timer? _timer;
  bool _cardAlive = false;
  bool _lastAttemptSucceeded = false;
  bool _inFlight = false;
  bool _ending = false;
  bool _endRequested = false;

  void syncTasks(Iterable<TaskInfo> tasks) {
    final snapshot = tasks.toList(growable: false);
    final task = IslandPresentation.selectTask(
      snapshot,
      preferredTaskId: _current?.taskId,
    );
    if (task == null) {
      end();
      return;
    }
    report(
      IslandPresentation.fromTask(
        task,
        queueCount: snapshot
            .where((task) => task.status == TaskStatus.pending)
            .length,
      ),
    );
  }

  void report(IslandPresentation value) {
    _current = value;
    _pending = value;
    _pump();
  }

  void end() {
    _current = null;
    _pending = null;
    _timer?.cancel();
    _timer = null;
    // A send which has not acknowledged yet can already have posted natively.
    if (!_ending && (_cardAlive || _inFlight || _lastAttempt != null)) {
      _endRequested = true;
    }
    _pump();
  }

  void _pump() {
    if (_inFlight) return;
    if (_endRequested) {
      _endRequested = false;
      _lastAttempt = null;
      _lastAttemptAt = null;
      _inFlight = true;
      _ending = true;
      unawaited(_cancelCard());
      return;
    }
    final value = _pending;
    if (value == null) return;
    final previous = _lastAttempt;
    if (_cardAlive &&
        _lastAttemptSucceeded &&
        previous != null &&
        value.hasSameContentAs(previous)) {
      _pending = null;
      _timer?.cancel();
      _timer = null;
      return;
    }
    final transition = previous == null || value.isTransitionFrom(previous);
    final elapsed = _lastAttemptAt == null
        ? _minInterval
        : _now().difference(_lastAttemptAt!);
    if (!transition && elapsed < _minInterval) {
      _timer ??= Timer(_minInterval - elapsed, () {
        _timer = null;
        _pump();
      });
      return;
    }
    _timer?.cancel();
    _timer = null;
    _pending = null;
    _lastAttempt = value;
    _lastAttemptSucceeded = false;
    // Failed attempts also occupy the interval, preventing permission retry spam.
    _lastAttemptAt = _now();
    _inFlight = true;
    unawaited(_postCard(value));
  }

  Future<void> _postCard(IslandPresentation value) async {
    try {
      if (await _sendProgress(value) == true) {
        _cardAlive = true;
        _lastAttemptSucceeded = true;
      }
    } catch (_) {
      // Notification failures must never interfere with task execution.
    } finally {
      _inFlight = false;
      _pump();
    }
  }

  Future<void> _cancelCard() async {
    try {
      await _endProgress();
      _cardAlive = false;
    } catch (_) {
      // Native cleanup may still be needed, even after a failed send. Let the
      // next explicit end retry; do not request another cancellation here.
      _cardAlive = true;
    } finally {
      _ending = false;
      _inFlight = false;
      _pump();
    }
  }
}
