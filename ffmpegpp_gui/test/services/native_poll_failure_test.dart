import 'dart:async';
import 'dart:convert';

import 'package:ffmpegpp_gui/services/diagnostic_trace.dart';
import 'package:ffmpegpp_gui/services/native_bridge.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:flutter_test/flutter_test.dart';

class _FailingPollBridge implements NativeBridge {
  bool failPoll = true;
  bool failShutdown = false;
  bool autoReply = true;
  int pollCount = 0;
  int shutdownCount = 0;
  final replies = <String>[];

  @override
  int init() => 0;

  @override
  int request(String encoded) {
    if (!failPoll && autoReply) {
      final request = jsonDecode(encoded) as Map<String, dynamic>;
      replies.add(jsonEncode({'id': request['id'], 'success': true}));
    }
    return 0;
  }

  @override
  String? poll() {
    pollCount++;
    if (failPoll) throw const FormatException('invalid native UTF-8');
    return replies.isEmpty ? null : replies.removeAt(0);
  }

  @override
  void shutdown() {
    shutdownCount++;
    if (failShutdown) throw StateError('shutdown failed');
  }
}

void main() {
  for (final failShutdown in [false, true]) {
    testWidgets('poll failure stops the bridge and resolves all waiters '
        '(shutdown throws: $failShutdown)', (tester) async {
      final bridge = _FailingPollBridge()..failShutdown = failShutdown;
      final process = NativeProcessManager.withBridgeFactory((_) => bridge);
      addTearDown(process.dispose);
      final errors = <String>[];
      final subscription = process.errors.listen(errors.add);
      addTearDown(subscription.cancel);
      await process.start('isolated-fake-bridge');
      Map<String, dynamic>? ready;
      Map<String, dynamic>? unbounded;
      Map<String, dynamic>? bounded;
      unawaited(process.waitForReady().then((value) => ready = value));
      unawaited(
        process
            .requestWithId('encoding', 'transcode')
            .then((value) => unbounded = value),
      );
      unawaited(
        process
            .requestWithTimeout('probe', 120)
            .then((value) => bounded = value),
      );

      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull);
      expect(process.isRunning, isFalse);
      expect(ready?['type'], 'error');
      expect(unbounded?['id'], 'encoding');
      expect(unbounded?['success'], isFalse);
      expect(bounded?['success'], isFalse);
      expect(errors, hasLength(1));
      expect(bridge.shutdownCount, 1);
      final polls = bridge.pollCount;
      await tester.pump(const Duration(seconds: 1));
      expect(bridge.pollCount, polls);

      bridge
        ..failPoll = false
        ..failShutdown = false;
      await process.start('restarted-fake-bridge');
      final restarted = process.requestWithId('encoding', 'transcode');
      await tester.pump(const Duration(milliseconds: 16));
      expect((await restarted)['success'], isTrue);
      await process.shutdown();
    });
  }

  testWidgets('delivery loss fails all waiters and shuts down exactly once', (
    tester,
  ) async {
    final bridge = _FailingPollBridge()
      ..failPoll = false
      ..autoReply = false;
    final process = NativeProcessManager.withBridgeFactory((_) => bridge);
    addTearDown(process.dispose);
    final errors = <String>[];
    final subscription = process.errors.listen(errors.add);
    addTearDown(subscription.cancel);
    await process.start('overflow-bridge');
    final ready = process.waitForReady();
    final unbounded = process.requestWithId('encoding', 'transcode');
    final bounded = process.requestWithTimeout('probe', 120);
    bridge.replies.addAll([
      jsonEncode({'type': 'transport_error'}),
      jsonEncode({'id': 'encoding', 'success': true}),
    ]);

    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
    expect(process.isRunning, isFalse);
    expect((await ready)['type'], 'error');
    expect((await unbounded)['success'], isFalse);
    expect((await bounded)['success'], isFalse);
    expect(errors.single, contains('响应已丢失'));
    expect(bridge.shutdownCount, 1);
    expect(bridge.pollCount, 1);
    await process.shutdown();
    expect(bridge.shutdownCount, 1);

    // Native init resets both queued messages and the reliable loss flag.
    bridge
      ..replies.clear()
      ..autoReply = true;
    await process.start('restarted-overflow-bridge');
    bridge.replies.add(jsonEncode({'type': 'ready'}));
    final restarted = process.requestWithId('encoding', 'transcode');
    await tester.pump(const Duration(milliseconds: 16));
    expect((await process.waitForReady())['type'], 'ready');
    expect((await restarted)['success'], isTrue);
    await process.shutdown();
    expect(bridge.shutdownCount, 2);
  });

  testWidgets('poll failure after a reply leaves no receive trace timer', (
    tester,
  ) async {
    final messages = <String>[];
    final trace = DiagnosticTrace(messages.add)..setEnabled(true);
    // The first poll consumes a reply; the next poll in the same burst fails.
    final bridge = _ReplyThenFailBridge(
      jsonEncode({'id': 'completed', 'success': true}),
    );
    final failing = NativeProcessManager.withBridgeFactory(
      (_) => bridge,
      trace: trace,
    );
    addTearDown(failing.dispose);
    await failing.start('reply-then-failure');
    final reply = failing.requestWithId('completed', 'transcode');
    // A busy worker may exhaust the wall-clock burst budget after the reply.
    for (var frame = 0; frame < 10 && failing.isRunning; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.takeException(), isNull);
    expect((await reply)['success'], isTrue);
    expect(failing.isRunning, isFalse);
    final messagesAfterFailure = messages.length;
    await tester.pump(const Duration(seconds: 1));
    expect(messages, hasLength(messagesAfterFailure));
  });

  testWidgets('poll failure invalidates a previously cached ready response', (
    tester,
  ) async {
    final bridge = _ReplyThenFailBridge(jsonEncode({'type': 'ready'}));
    final process = NativeProcessManager.withBridgeFactory((_) => bridge);
    addTearDown(process.dispose);
    await process.start('ready-then-failure');
    for (var frame = 0; frame < 10 && process.isRunning; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.takeException(), isNull);
    expect(process.isRunning, isFalse);
    expect((await process.waitForReady())['type'], 'error');
  });
}

class _ReplyThenFailBridge extends _FailingPollBridge {
  _ReplyThenFailBridge(this.reply);

  String? reply;

  @override
  String? poll() {
    final next = reply;
    reply = null;
    if (next != null) return next;
    return super.poll();
  }
}
