import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

const _deadline = Duration(seconds: 5);

class _GatedBind {
  final bound = Completer<HttpServer>();
  final _released = Completer<void>();
  final _servers = <HttpServer>[];
  int calls = 0;

  Future<HttpServer> bind(InternetAddress address, int port) async {
    calls++;
    final server = await HttpServer.bind(address, port);
    _servers.add(server);
    if (!bound.isCompleted) bound.complete(server);
    await _released.future;
    return server;
  }

  void release() {
    if (!_released.isCompleted) _released.complete();
  }

  Future<void> close() async {
    release();
    for (final server in _servers) {
      await server.close(force: true);
    }
  }
}

Future<void> _expectPortReleased(int port) async {
  final replacement = await ServerSocket.bind(
    InternetAddress.loopbackIPv4,
    port,
  );
  await replacement.close();
}

Future<void> _expectServing(int port) async {
  final client = HttpClient()..connectionTimeout = _deadline;
  try {
    final request = await client.get('127.0.0.1', port, '/');
    final response = await request.close().timeout(_deadline);
    expect(response.statusCode, HttpStatus.methodNotAllowed);
    await response.drain<void>();
  } finally {
    client.close(force: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late AppState state;

  setUp(() {
    state = AppState();
    state.config.mcpHost = '127.0.0.1';
    state.config.mcpPort = 0;
  });

  tearDown(() async {
    await state.stopMcpServer().timeout(_deadline);
    state.dispose();
  });

  _GatedBind gateNextBind() {
    final gate = _GatedBind();
    state.mcpBindForTest = gate.bind;
    addTearDown(gate.close);
    return gate;
  }

  test(
    'concurrent starts bind one server and stop releases its port',
    () async {
      final gate = gateNextBind();
      final first = state.startMcpServer();
      final second = state.startMcpServer();
      final server = await gate.bound.future.timeout(_deadline);
      final port = server.port;
      gate.release();

      expect(await first.timeout(_deadline), isTrue);
      expect(await second.timeout(_deadline), isTrue);
      expect(gate.calls, 1);
      await _expectServing(port);
      await state.stopMcpServer();
      expect(state.mcpRunning, isFalse);
      await _expectPortReleased(port);
    },
  );

  test(
    'dispose during bind closes a late server without publishing it',
    () async {
      final gate = gateNextBind();
      final starting = state.startMcpServer();
      final port = (await gate.bound.future.timeout(_deadline)).port;

      state.dispose();
      gate.release();

      expect(await starting.timeout(_deadline), isFalse);
      expect(state.mcpRunning, isFalse);
      expect(state.mcpToken, isNull);
      await _expectPortReleased(port);
    },
  );

  test('stop during bind waits for the late socket to be closed', () async {
    final gate = gateNextBind();
    final starting = state.startMcpServer();
    final port = (await gate.bound.future.timeout(_deadline)).port;
    final stopping = state.stopMcpServer();
    gate.release();

    await stopping.timeout(_deadline);
    expect(await starting, isFalse);
    expect(state.mcpRunning, isFalse);
    await _expectPortReleased(port);
  });

  test('a stopped late start cannot replace a restarted live server', () async {
    final gate = gateNextBind();
    final oldStart = state.startMcpServer();
    final oldPort = (await gate.bound.future.timeout(_deadline)).port;
    final stopping = state.stopMcpServer();
    late int currentPort;
    state.mcpBindForTest = (address, port) async {
      final server = await HttpServer.bind(address, port);
      currentPort = server.port;
      return server;
    };

    expect(await state.startMcpServer(), isTrue);
    gate.release();
    await stopping.timeout(_deadline);
    expect(await oldStart, isFalse);
    expect(state.mcpRunning, isTrue);
    await _expectServing(currentPort);
    await _expectPortReleased(oldPort);
  });

  test(
    'a stale bind failure leaves a restarted server and its status intact',
    () async {
      final oldBind = Completer<HttpServer>();
      state.mcpBindForTest = (_, _) => oldBind.future;
      final oldStart = state.startMcpServer();
      final stopping = state.stopMcpServer();
      late int currentPort;
      state.mcpBindForTest = (address, port) async {
        final server = await HttpServer.bind(address, port);
        currentPort = server.port;
        return server;
      };

      expect(await state.startMcpServer(), isTrue);
      oldBind.completeError(const SocketException('old bind failed'));
      await stopping.timeout(_deadline);
      expect(await oldStart, isFalse);
      expect(state.mcpRunning, isTrue);
      expect(state.mcpError, isNull);
      await _expectServing(currentPort);
    },
  );

  test(
    'a failed start can be retried and disposed state cannot bind',
    () async {
      state.mcpBindForTest = (_, _) =>
          throw const SocketException('bind failed');
      expect(await state.startMcpServer(), isFalse);
      state.mcpBindForTest = null;
      expect(await state.startMcpServer(), isTrue);
      state.dispose();
      final gate = gateNextBind();

      expect(await state.startMcpServer(), isFalse);
      expect(gate.calls, 0);
      expect(state.mcpRunning, isFalse);
    },
  );
}
