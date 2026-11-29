import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:ffmpegpp_gui/services/panel_process_ipc.dart';
import 'package:flutter_test/flutter_test.dart';

const _deadline = Duration(seconds: 5);
const _handshakeTimeout = Duration(milliseconds: 250);
final _token = 'a' * 43;

class _HandshakeHost {
  _HandshakeHost._(this.directory, this.server, this.reply) {
    _accept = server.listen((socket) {
      _peer = socket;
      _input = socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              final request = jsonDecode(line) as Map<String, dynamic>;
              if (!handshake.isCompleted) handshake.complete();
              final response = reply?.call(request['id'] as int);
              if (response != null) {
                socket.write('${jsonEncode(response)}\n');
              }
            },
            onDone: () {
              if (!disconnected.isCompleted) disconnected.complete();
            },
          );
    });
  }

  final Directory directory;
  final ServerSocket server;
  final Map<String, dynamic>? Function(int id)? reply;
  final handshake = Completer<void>();
  final disconnected = Completer<void>();
  late final StreamSubscription<Socket> _accept;
  StreamSubscription<String>? _input;
  Socket? _peer;

  String get path => '${directory.path}/p.sock';

  static Future<_HandshakeHost> create({
    Map<String, dynamic>? Function(int id)? reply,
  }) async {
    final directory = await Directory.systemTemp.createTemp('panel-life-');
    final server = await ServerSocket.bind(
      InternetAddress(
        '${directory.path}/p.sock',
        type: InternetAddressType.unix,
      ),
      0,
    );
    return _HandshakeHost._(directory, server, reply);
  }

  Future<void> close() async {
    _peer?.destroy();
    await _input?.cancel();
    await _accept.cancel();
    await server.close();
    await directory.delete(recursive: true);
  }
}

Future<Socket> _connect(String path) => Socket.connect(
  InternetAddress(path, type: InternetAddressType.unix),
  0,
  timeout: _deadline,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Linux panel socket lifecycle', () {
    setUp(() {
      MultiWindowService.resetForTesting();
      MultiWindowService.debugIsLinux = true;
      MultiWindowService.debugLinuxHandshakeTimeout = _handshakeTimeout;
    });

    tearDown(() async {
      await MultiWindowService.disconnectLinuxGuest().timeout(_deadline);
      await MultiWindowService.closeAll().timeout(_deadline);
      MultiWindowService.resetForTesting();
    });

    Future<_HandshakeHost> configureHost({
      Map<String, dynamic>? Function(int id)? reply,
    }) async {
      final host = await _HandshakeHost.create(reply: reply);
      addTearDown(host.close);
      MultiWindowService.configureLinuxGuest(
        socketPath: host.path,
        token: _token,
      );
      return host;
    }

    test('guest handshake timeout closes its socket', () async {
      final host = await configureHost();
      await expectLater(
        MultiWindowService.installGuest((_, _) async => null),
        throwsA(isA<TimeoutException>()),
      );
      await host.handshake.future.timeout(_deadline);
      await host.disconnected.future.timeout(_deadline);
      expect(await MultiWindowService.invokeHost('after-timeout'), isNull);
    });

    test('guest handshake error replies close its socket', () async {
      final host = await configureHost(
        reply: (id) => {'replyTo': id, 'error': 'handshake_failed'},
      );
      await expectLater(
        MultiWindowService.installGuest((_, _) async => null),
        throwsA(isA<StateError>()),
      );
      await host.disconnected.future.timeout(_deadline);
    });

    test('rejected guest authentication closes its socket', () async {
      final host = await configureHost(
        reply: (id) => {'replyTo': id, 'result': false},
      );
      await expectLater(
        MultiWindowService.installGuest((_, _) async => null),
        throwsA(isA<StateError>()),
      );
      await host.disconnected.future.timeout(_deadline);
    });

    test('disconnect cancels a handshake that is still pending', () async {
      MultiWindowService.debugLinuxHandshakeTimeout = const Duration(hours: 1);
      final host = await configureHost();
      final installing = expectLater(
        MultiWindowService.installGuest((_, _) async => null),
        throwsA(isA<StateError>()),
      );
      await host.handshake.future.timeout(_deadline);
      await MultiWindowService.disconnectLinuxGuest().timeout(_deadline);

      await installing.timeout(_deadline);
      await host.disconnected.future.timeout(_deadline);
    });

    test('an authenticated guest remains usable until disconnected', () async {
      MultiWindowService.debugLinuxHandshakeTimeout = const Duration(hours: 1);
      final host = await configureHost(
        reply: (id) => {'replyTo': id, 'result': true},
      );
      expect(
        await MultiWindowService.installGuest((_, _) async => null),
        isNull,
      );
      expect(await MultiWindowService.invokeHost('round-trip'), isTrue);
      await MultiWindowService.disconnectLinuxGuest();
      await host.disconnected.future.timeout(_deadline);
    });

    test(
      'closing the host releases every accepted unhandshaken socket',
      () async {
        MultiWindowService.debugLinuxHandshakeTimeout = const Duration(
          hours: 1,
        );
        await MultiWindowService.installHost();
        final path = MultiWindowService.debugLinuxSocketPath!;
        final accepted = Completer<void>();
        var count = 0;
        MultiWindowService.debugLinuxOnConnectionAccepted = () {
          if (++count == 2) accepted.complete();
        };
        final ended = <Future<void>>[];
        for (var i = 0; i < 2; i++) {
          final socket = await _connect(path);
          addTearDown(socket.destroy);
          ended.add(socket.drain<void>());
        }
        await accepted.future.timeout(_deadline);

        await MultiWindowService.closeAll().timeout(_deadline);
        await Future.wait(ended).timeout(_deadline);
        expect(MultiWindowService.debugLinuxSocketPath, isNull);
        expect(await File(path).parent.exists(), isFalse);

        await MultiWindowService.installHost();
        expect(MultiWindowService.debugLinuxSocketPath, isNotNull);
        expect(MultiWindowService.debugLinuxSocketPath, isNot(path));
      },
    );

    test(
      'unhandshaken peers time out and release the connection limit',
      () async {
        await MultiWindowService.installHost();
        final path = MultiWindowService.debugLinuxSocketPath!;
        final ended = <Future<void>>[];
        for (var i = 0; i < DetachedPanel.values.length; i++) {
          final socket = await _connect(path);
          addTearDown(socket.destroy);
          ended.add(socket.drain<void>());
        }
        await Future.wait(ended).timeout(_deadline);

        final client = PanelProcessIpc(await _connect(path));
        addTearDown(client.close);
        expect(
          await client.invoke('ipc.handshake', {'token': _token}, _deadline),
          isFalse,
        );
      },
    );

    test(
      'closing during host startup does not leave a late listener',
      () async {
        final starting = MultiWindowService.installHost();
        final closing = MultiWindowService.closeAll();
        await Future.wait([starting, closing]).timeout(_deadline);
        expect(MultiWindowService.debugLinuxSocketPath, isNull);

        await MultiWindowService.installHost();
        expect(MultiWindowService.debugLinuxSocketPath, isNotNull);
      },
    );
  }, skip: !Platform.isLinux);
}
