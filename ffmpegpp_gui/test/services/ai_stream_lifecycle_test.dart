import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/services/ai_stream_client.dart';
import 'package:flutter_ai_sdk/flutter_ai_sdk.dart' as ai;
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late RobustAiHttpClient client;
  late StreamSubscription<HttpRequest> requests;
  final dripTimers = <Timer>[];
  final sockets = <Socket>[];

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    client = RobustAiHttpClient(const ai.AIConfig(apiKey: 'test'));
  });

  tearDown(() async {
    client.dispose();
    for (final timer in dripTimers) {
      timer.cancel();
    }
    dripTimers.clear();
    for (final socket in sockets) {
      socket.destroy();
    }
    sockets.clear();
    await requests.cancel();
    await server.close(force: true);
  });

  String endpoint(String path) => 'http://127.0.0.1:${server.port}/$path';

  Future<void> dripError(
    HttpResponse response,
    Completer<void> started,
    Completer<void> disconnected,
  ) async {
    // Observe the TCP peer closing, independent of HttpResponse.close().
    final socket = await response.detachSocket(writeHeaders: false);
    sockets.add(socket);
    void markDisconnected() {
      if (!disconnected.isCompleted) disconnected.complete();
    }

    socket.listen(
      (_) {},
      onDone: markDisconnected,
      onError: (Object _) => markDisconnected(),
    );
    unawaited(
      socket.done.then<void>((_) {}, onError: (Object _) => markDisconnected()),
    );
    socket.write(
      'HTTP/1.1 500 Internal Server Error\r\n'
      'Transfer-Encoding: chunked\r\n\r\n',
    );
    var chunks = 0;
    final timer = Timer.periodic(const Duration(milliseconds: 20), (
      timer,
    ) async {
      try {
        socket.write('f\r\nupstream error \r\n');
        await socket.flush();
        // Give the client multiple body chunks before requesting cancellation.
        if (++chunks == 3 && !started.isCompleted) started.complete();
      } on Object {
        markDisconnected();
        timer.cancel();
      }
    });
    dripTimers.add(timer);
  }

  for (final dispose in [false, true]) {
    test(
      '${dispose ? 'dispose' : 'cancel'} closes a trickling HTTP error body',
      () async {
        final started = Completer<void>();
        final disconnected = Completer<void>();
        requests = server.listen((request) async {
          await request.drain<void>();
          await dripError(request.response, started, disconnected);
        });
        final errors = <Object>[];
        final done = Completer<void>();
        final subscription = client
            .postStream(endpoint('error'), body: {'model': 'test'})
            .listen(
              (_) => fail('An HTTP error must not emit model output'),
              onError: errors.add,
              onDone: done.complete,
            );
        await started.future.timeout(const Duration(seconds: 2));
        if (dispose) {
          client.dispose();
          await done.future.timeout(const Duration(seconds: 1));
          expect(errors, [isA<ai.AINetworkError>()]);
        } else {
          await subscription.cancel().timeout(const Duration(seconds: 1));
          expect(errors, isEmpty);
        }
        await disconnected.future.timeout(const Duration(seconds: 1));
      },
    );
  }

  test('canceling an error body leaves another request usable', () async {
    final started = Completer<void>();
    final disconnected = Completer<void>();
    final liveResponse = Completer<HttpResponse>();
    requests = server.listen((request) async {
      await request.drain<void>();
      if (request.uri.path == '/error') {
        await dripError(request.response, started, disconnected);
      } else {
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.write('data: first\n\n');
        await request.response.flush();
        liveResponse.complete(request.response);
      }
    });
    final output = <String>[];
    final liveDone = client
        .postStream(endpoint('live'), body: {'model': 'test'})
        .forEach(output.add);
    final response = await liveResponse.future.timeout(
      const Duration(seconds: 2),
    );
    final errorStream = client
        .postStream(endpoint('error'), body: {'model': 'test'})
        .listen((_) => fail('Unexpected HTTP error output'));
    await started.future.timeout(const Duration(seconds: 2));
    await errorStream.cancel().timeout(const Duration(seconds: 1));
    await disconnected.future.timeout(const Duration(seconds: 1));
    response.write('data: [DONE]\n\n');
    await response.close();
    await liveDone.timeout(const Duration(seconds: 1));
    expect(output, ['data: first', 'data: [DONE]']);
  });

  test('classifies a truncated HTTP error using its received body', () async {
    requests = server.listen((request) async {
      await request.drain<void>();
      final socket = await request.response.detachSocket(writeHeaders: false);
      sockets.add(socket);
      socket.listen((_) {}, onError: (Object _) {});
      unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
      socket.write(
        'HTTP/1.1 500 Internal Server Error\r\n'
        'Content-Length: 1024\r\n\r\nupstream interrupted',
      );
      await socket.flush();
      socket.destroy();
    });
    await expectLater(
      client.postStream(endpoint('error'), body: {'model': 'test'}),
      emitsError(
        isA<ai.AIServerError>().having(
          (error) => error.message,
          'message',
          contains('upstream interrupted'),
        ),
      ),
    );
  });
}
