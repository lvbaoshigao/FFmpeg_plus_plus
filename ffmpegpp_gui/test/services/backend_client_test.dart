import 'dart:async';

import 'package:ffmpegpp_gui/services/backend_client.dart';
import 'package:ffmpegpp_gui/services/diagnostic_trace.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:flutter_test/flutter_test.dart';

class _BackendProcess extends NativeProcessManager {
  final replies = StreamController<Map<String, dynamic>>.broadcast();
  Future<Map<String, dynamic>> Function()? reply;
  String? lastAction;
  String? lastTaskId;
  Map<String, dynamic>? lastParams;
  List<String>? lastCancelledIds;

  @override
  void cancel([List<String>? taskIds]) {
    lastCancelledIds = taskIds;
  }

  @override
  Future<Map<String, dynamic>> requestWithId(
    String id,
    String action, [
    Map<String, dynamic>? params,
  ]) {
    lastTaskId = id;
    lastAction = action;
    lastParams = params;
    return reply!();
  }

  @override
  Stream<Map<String, dynamic>> get responses => replies.stream;

  @override
  Future<Map<String, dynamic>> request(
    String action, [
    Map<String, dynamic>? params,
  ]) => reply!();

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String action,
    int timeoutSec, [
    Map<String, dynamic>? params,
  ]) => reply!();

  @override
  Future<Map<String, dynamic>> pause(List<String> taskIds) => reply!();

  @override
  Future<Map<String, dynamic>> resume(List<String> taskIds) => reply!();
}

void main() {
  late _BackendProcess process;
  late BackendClient client;
  late DiagnosticTrace trace;
  late List<String> messages;

  setUp(() {
    messages = [];
    trace = DiagnosticTrace(messages.add)..setEnabled(true);
    process = _BackendProcess();
    client = BackendClient(process, trace: trace);
  });

  tearDown(() async {
    client.dispose();
    await process.replies.close();
    process.dispose();
  });

  test('task probe keeps cancellation ID without advertising pause', () async {
    final result = Completer<Map<String, dynamic>>();
    process.reply = () => result.future;
    final pending = client.probeForTask('owned-task', 'private-current-input');
    expect(process.lastTaskId, 'owned-task');
    expect(process.lastAction, 'probe');
    expect(process.lastParams, {'filepath': 'private-current-input'});
    expect(client.isTaskRunning('owned-task'), isFalse);
    client.cancel(['owned-task']);
    expect(process.lastCancelledIds, ['owned-task']);
    result.complete({'success': false, 'cancelled': true});
    expect((await pending)['cancelled'], isTrue);
    expect(messages.join(' '), isNot(contains('private-current-input')));
  });

  test('duplicate task does not remove the active task pause state', () async {
    final firstReply = Completer<Map<String, dynamic>>();
    var started = 0;
    process.reply = () {
      started++;
      return firstReply.future;
    };
    final first = client.transcode('same-task',
        input: 'input.mkv', output: 'output.mkv', options: {});
    expect(client.isTaskRunning('same-task'), isTrue);
    Map<String, dynamic>? duplicate;
    unawaited(client.extractFrame('same-task',
        input: 'input.mkv', output: 'frame.png', time: 0).then((reply) {
      duplicate = reply;
    }));
    await Future<void>.delayed(Duration.zero);
    try {
      expect(started, 1);
      expect(duplicate?['success'], isFalse);
      expect(client.isTaskRunning('same-task'), isTrue);
    } finally {
      firstReply.complete({'success': true});
      expect((await first)['success'], isTrue);
    }
    expect(client.isTaskRunning('same-task'), isFalse);
  });

  test('pairs backend spans and records only response counts', () async {
    process.reply = () async => {
      'success': true,
      'data': ['private-result-path'],
    };

    expect((await client.probe('private-input-path'))['success'], isTrue);

    final start = messages.singleWhere(
      (message) => message.startsWith('backend.request.start '),
    );
    final result = messages.singleWhere(
      (message) => message.startsWith('backend.request.result '),
    );
    expect(start, contains('action=probe'));
    expect(start, contains('requestFields=1'));
    expect(result, contains('responseFields=2'));
    expect(result, contains('itemCount=1'));
    expect(result, contains('success=true'));
    expect(
      RegExp(r'opId=(\d+)').firstMatch(start)!.group(1),
      RegExp(r'opId=(\d+)').firstMatch(result)!.group(1),
    );
    expect(messages.join(' '), isNot(contains('private-')));
  });

  test(
    'classifies malformed replies and pause resume failures safely',
    () async {
      process.reply = () async => {'success': 'private-invalid-value'};
      await client.checkEnv();
      process.reply = () async => {
        'success': false,
        'error': 'private-raw-error',
      };
      await client.pause('private-task-id');
      await client.resume('private-task-id');

      final results = messages
          .where((message) => message.startsWith('backend.request.result '))
          .toList();
      expect(results, hasLength(3));
      expect(results.first, contains('failureKind=malformed_response'));
      expect(results[1], contains('action=pause'));
      expect(results[2], contains('action=resume'));
      expect(results[1], contains('failureKind=backend_rejected'));
      expect(messages.join(' '), isNot(contains('private-')));
    },
  );

  test('pairs thrown transport failures without raw errors', () async {
    process.reply = () => Future.error(TimeoutException('private-secret'));

    await expectLater(client.checkEnv(), throwsA(isA<TimeoutException>()));

    expect(messages.last, contains('failureKind=timeout'));
    expect(messages.last, contains('success=false'));
    expect(messages.join(' '), isNot(contains('private-')));
  });

  test('does not emit late or new results after disposal', () async {
    final pending = Completer<Map<String, dynamic>>();
    process.reply = () => pending.future;
    final request = client.checkEnv();
    client.dispose();
    final count = messages.length;
    pending.complete({'success': true});
    expect((await request)['success'], isTrue);
    process.reply = () async => {'success': true};
    await client.checkEnv();
    expect(messages, hasLength(count));
  });

  test('does not revive a request across diagnostic enable cycles', () async {
    final pending = Completer<Map<String, dynamic>>();
    process.reply = () => pending.future;
    final request = client.checkEnv();
    trace.setEnabled(false);
    trace.setEnabled(true);
    final count = messages.length;
    pending.complete({'success': true});
    await request;
    expect(messages, hasLength(count));
  });

  test(
    'media compression forwards degree and preserves result details',
    () async {
      final response = <String, dynamic>{
        'success': true,
        'data': {
          'compressed': false,
          'retained_original': true,
          'input_size': 800,
          'output_size': 800,
          'reason': 'Already compact',
        },
      };
      process.reply = () async => response;
      expect(
        await client.mediaCompress(
          'private-task',
          input: '/private/source.flac',
          output: '/private/output.flac',
          level: 'strong',
        ),
        same(response),
      );
      expect(process.lastTaskId, 'private-task');
      expect(process.lastAction, 'media_compress');
      expect(process.lastParams, {
        'input': '/private/source.flac',
        'output': '/private/output.flac',
        'level': 'strong',
      });
      expect(messages.join(' '), isNot(contains('/private/')));
    },
  );

  test('disabled diagnostics preserve the backend result', () async {
    trace.setEnabled(false);
    final response = {'success': false, 'error': 'private-error'};
    process.reply = () async => response;
    expect(await client.checkEnv(), same(response));
    expect(messages, isEmpty);
  });
}
