import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

const _deadline = Duration(seconds: 5);

class _Headers implements HttpHeaders {
  @override
  ContentType? contentType;

  @override
  String? value(String name) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response implements HttpResponse {
  _Response({this.failWrite = false, this.failClose = false, this.closeGate});

  final bool failWrite;
  final bool failClose;
  final Completer<void>? closeGate;
  final closeCalled = Completer<void>();
  final body = StringBuffer();
  int closeCount = 0;

  @override
  int statusCode = HttpStatus.ok;

  @override
  final HttpHeaders headers = _Headers();

  @override
  void write(Object? object) {
    if (failWrite) {
      throw const SocketException('peer disconnected during write');
    }
    body.write(object);
  }

  @override
  Future<void> close() async {
    closeCount++;
    if (!closeCalled.isCompleted) closeCalled.complete();
    await closeGate?.future;
    if (failClose) {
      throw const SocketException('peer disconnected during close');
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request extends Stream<Uint8List> implements HttpRequest {
  _Request(this.response, {this.method = 'GET'});

  @override
  final _Response response;

  @override
  final String method;

  @override
  int get contentLength => -1;

  @override
  Uri get uri => Uri(path: '/');

  @override
  final HttpHeaders headers = _Headers();

  @override
  HttpConnectionInfo? get connectionInfo => null;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      Stream<Uint8List>.value(
        utf8.encode('{"jsonrpc":"2.0","id":1,"method":"ping"}'),
      ).listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Server extends Stream<HttpRequest> implements HttpServer {
  final requests = StreamController<HttpRequest>();

  @override
  StreamSubscription<HttpRequest> listen(
    void Function(HttpRequest)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => requests.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Future<HttpServer> close({bool force = false}) async {
    await requests.close();
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _settle() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

Future<void> _captureUnhandled(
  Future<void> Function(List<Object> errors) action,
) async {
  final errors = <Object>[];
  final done = Completer<void>();
  runZonedGuarded(() async {
    try {
      await action(errors);
      done.complete();
    } catch (error, stack) {
      done.completeError(error, stack);
    }
  }, (error, _) => errors.add(error));
  await done.future.timeout(_deadline);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> withServer(
    Future<void> Function(_Server server, AppState state) body,
  ) async {
    final server = _Server();
    final state = AppState()..mcpBindForTest = (_, _) async => server;
    state.config.mcpHost = '127.0.0.1';
    state.config.mcpPort = 0;
    try {
      expect(await state.startMcpServer(), isTrue);
      await body(server, state);
    } finally {
      await state.stopMcpServer();
      state.dispose();
    }
  }

  Future<void> expectPing(_Server server) async {
    final response = _Response();
    server.requests.add(_Request(response, method: 'POST'));
    await response.closeCalled.future.timeout(_deadline);
    await _settle();
    expect(response.statusCode, HttpStatus.ok);
    expect(jsonDecode(response.body.toString()), {
      'jsonrpc': '2.0',
      'id': 1,
      'result': <String, dynamic>{},
    });
  }

  test('failed response closes stay contained and release request slots', () {
    return _captureUnhandled((errors) async {
      await withServer((server, state) async {
        for (var i = 0; i < 16; i++) {
          final response = _Response(failClose: true);
          server.requests.add(_Request(response));
          await response.closeCalled.future.timeout(_deadline);
          await _settle();
        }
        await expectPing(server);
        expect(errors, isEmpty);
      });
    });
  });

  test('synchronous write failure still closes the response', () {
    return _captureUnhandled((errors) async {
      await withServer((server, state) async {
        final response = _Response(failWrite: true, failClose: true);
        server.requests.add(_Request(response));
        await _settle();
        expect(response.closeCount, greaterThan(0));
        await expectPing(server);
        expect(errors, isEmpty);
      });
    });
  });

  for (final failWrite in [false, true]) {
    test('busy rejection owns response errors (write fails: $failWrite)', () {
      return _captureUnhandled((errors) async {
        await withServer((server, state) async {
          final gate = Completer<void>();
          final held = List.generate(8, (_) => _Response(closeGate: gate));
          try {
            for (final response in held) {
              server.requests.add(_Request(response));
            }
            await Future.wait(
              held.map((response) => response.closeCalled.future),
            );
            final busy = _Response(failWrite: failWrite, failClose: true);
            server.requests.add(_Request(busy));
            await _settle();
            expect(busy.statusCode, HttpStatus.serviceUnavailable);
            expect(busy.closeCount, greaterThan(0));
            if (!failWrite) {
              expect(
                (jsonDecode(busy.body.toString()) as Map)['error']['code'],
                -32000,
              );
            }
          } finally {
            gate.completeError(
              const SocketException('held peers disconnected'),
            );
          }
          await _settle();
          await expectPing(server);
          expect(errors, isEmpty);
        });
      });
    });
  }
}
