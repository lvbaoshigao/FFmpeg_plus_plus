import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:ffmpegpp_gui/services/panel_process_ipc.dart';
import 'package:flutter_test/flutter_test.dart';

const _deadline = Duration(seconds: 5);

class _PanelProcess implements Process {
  _PanelProcess() {
    _input = IOSink(_inputBytes.sink);
    _inputBytes.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (!token.isCompleted) token.complete(line);
        });
  }

  final _inputBytes = StreamController<List<int>>();
  late final IOSink _input;
  final token = Completer<String>();
  final exited = Completer<int>();
  final killRequested = Completer<void>();
  final signals = <ProcessSignal>[];
  final events = <Object>[];
  bool exitOnKill = true;
  bool signalAccepted = true;
  bool throwSignals = false;
  bool stdinUnavailable = false;
  Object? exitFailure;

  void finish([int code = 0]) {
    if (exited.isCompleted) return;
    events.add('exit');
    exited.complete(code);
  }

  Future<void> dispose() async {
    finish();
    await _input.close();
  }

  @override
  int get pid => 42;

  @override
  Future<int> get exitCode =>
      exitFailure == null ? exited.future : Future<int>.error(exitFailure!);

  @override
  Stream<List<int>> get stdout => const Stream<List<int>>.empty();

  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();

  @override
  IOSink get stdin {
    if (stdinUnavailable) throw StateError('Panel token pipe unavailable');
    return _input;
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    events.add(signal);
    if (signal == ProcessSignal.sigkill && !killRequested.isCompleted) {
      killRequested.complete();
    }
    if (throwSignals) throw StateError('Signal delivery failed');
    if (signal == ProcessSignal.sigkill && exitOnKill) finish(137);
    return signalAccepted;
  }
}

class _Launch {
  _Launch({bool held = false}) {
    if (!held) release();
  }

  final process = _PanelProcess();
  final started = Completer<List<String>>();
  final result = Completer<Process>();

  Future<Process> start(List<String> arguments) {
    started.complete(arguments);
    return result.future;
  }

  void release() {
    if (!result.isCompleted) result.complete(process);
  }
}

class _Host implements PanelHostDelegate {
  final gone = <DetachedPanel>[];

  @override
  Future<dynamic> onPanelRequest(
    String method,
    Map<String, dynamic> args,
  ) async => {'panel': args['panel']};

  @override
  Map<String, dynamic> panelSnapshot(DetachedPanel panel) => {
    'panel': panel.id,
  };

  @override
  void onPanelWindowGone(DetachedPanel panel) => gone.add(panel);
}

class _PanelPeer {
  _PanelPeer(this.connection);

  final PanelProcessIpc connection;
  final closed = Completer<void>();

  static Future<_PanelPeer> connect(
    _Launch launch, {
    bool exitOnClose = false,
  }) async {
    final arguments = await launch.started.future.timeout(_deadline);
    final args = DetachedWindowArgs.tryParse(arguments[1])!;
    final token = await launch.process.token.future.timeout(_deadline);
    final socket = await Socket.connect(
      InternetAddress(args.ipcSocketPath!, type: InternetAddressType.unix),
      0,
      timeout: _deadline,
    );
    final peer = _PanelPeer(PanelProcessIpc(socket));
    peer.connection.onClosed = () {
      if (!peer.closed.isCompleted) peer.closed.complete();
    };
    peer.connection.onRequest = (method, _) {
      if (method == PanelPush.closeWindow) {
        launch.process.events.add('close');
        if (exitOnClose) launch.process.finish();
      }
      return true;
    };
    expect(
      await peer.connection.invoke('ipc.handshake', {
        'token': token,
      }, _deadline),
      isTrue,
    );
    await peer.connection.invoke(PanelMethod.ready, {
      'panel': args.panel.id,
    }, _deadline);
    return peer;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Linux owned panel process cleanup', () {
    late List<_Launch> launches;
    late List<Future<String?>> openings;
    late List<_PanelPeer> peers;
    late _Host host;

    setUp(() {
      launches = [];
      openings = [];
      peers = [];
      host = _Host();
      MultiWindowService.resetForTesting();
      MultiWindowService.debugIsLinux = true;
      MultiWindowService.debugLinuxProcessExitTimeout = const Duration(
        milliseconds: 25,
      );
      MultiWindowService.delegate = host;
      var nextLaunch = 0;
      MultiWindowService.debugLinuxProcessStarter = (_, arguments) =>
          launches[nextLaunch++].start(arguments);
    });

    tearDown(() async {
      for (final launch in launches) {
        launch.process.exitFailure = null;
        launch.release();
        launch.process.finish();
      }
      await Future.wait(openings).timeout(_deadline);
      await MultiWindowService.closeAll().timeout(_deadline);
      await Future.wait(peers.map((peer) => peer.connection.close()));
      await Future.wait(launches.map((launch) => launch.process.dispose()));
      MultiWindowService.resetForTesting();
    });

    _Launch launch({bool held = false}) {
      final entry = _Launch(held: held);
      launches.add(entry);
      return entry;
    }

    Future<String?> open() {
      final opening = MultiWindowService.openPanel(
        DetachedPanel.ai,
        lang: 'en',
      );
      openings.add(opening);
      return opening;
    }

    Future<_PanelPeer> connect(
      _Launch launch, {
      bool exitOnClose = false,
    }) async {
      final peer = await _PanelPeer.connect(launch, exitOnClose: exitOnClose);
      peers.add(peer);
      return peer;
    }

    test('graceful exit closes IPC without sending signals', () async {
      final child = launch();
      final opening = open();
      final peer = await connect(child, exitOnClose: true);
      expect(await opening.timeout(_deadline), DetachedPanel.ai.id);

      await MultiWindowService.closePanel(DetachedPanel.ai).timeout(_deadline);
      await peer.closed.future.timeout(_deadline);

      expect(child.process.events, ['close', 'exit']);
      expect(child.process.signals, isEmpty);
      expect(MultiWindowService.isOpen(DetachedPanel.ai), isFalse);
    });

    test('TERM resistance escalates to KILL and waits for exit', () async {
      final child = launch();
      child.process.exitOnKill = false;
      final opening = open();
      final peer = await connect(child);
      expect(await opening.timeout(_deadline), DetachedPanel.ai.id);
      var closeFinished = false;
      final closing = MultiWindowService.closePanel(DetachedPanel.ai).then((_) {
        closeFinished = true;
      });

      await child.process.killRequested.future.timeout(_deadline);
      expect(closeFinished, isFalse);
      expect(child.process.exited.isCompleted, isFalse);
      expect(child.process.signals, [
        ProcessSignal.sigterm,
        ProcessSignal.sigkill,
      ]);
      child.process.finish(137);
      await closing.timeout(_deadline);
      await peer.closed.future.timeout(_deadline);

      expect(child.process.events, [
        'close',
        ProcessSignal.sigterm,
        ProcessSignal.sigkill,
        'exit',
      ]);
      expect(MultiWindowService.isOpen(DetachedPanel.ai), isFalse);
    });

    test(
      'failed KILL still closes IPC and closeAll retries ownership',
      () async {
        final child = launch();
        child.process.exitOnKill = false;
        child.process.signalAccepted = false;
        final opening = open();
        final peer = await connect(child);
        expect(await opening.timeout(_deadline), DetachedPanel.ai.id);
        final socketPath = MultiWindowService.debugLinuxSocketPath!;

        await MultiWindowService.closePanel(DetachedPanel.ai)
            .timeout(_deadline);
        await peer.closed.future.timeout(_deadline);
        expect(child.process.exited.isCompleted, isFalse);
        expect(child.process.signals, [
          ProcessSignal.sigterm,
          ProcessSignal.sigkill,
        ]);
        expect(MultiWindowService.isOpen(DetachedPanel.ai), isFalse);

        child.process.exitOnKill = true;
        child.process.signalAccepted = true;
        await MultiWindowService.closeAll().timeout(_deadline);
        expect(await child.process.exitCode, 137);
        expect(child.process.signals, [
          ProcessSignal.sigterm,
          ProcessSignal.sigkill,
          ProcessSignal.sigterm,
          ProcessSignal.sigkill,
        ]);
        expect(await File(socketPath).parent.exists(), isFalse);
        await MultiWindowService.closeAll().timeout(_deadline);
        expect(child.process.signals, hasLength(4));
      },
    );

    test('reaps a real Linux child that ignores TERM', () async {
      final directory = await Directory.systemTemp.createTemp('panel-reap-');
      final marker = File('${directory.path}/ready');
      final ready = Completer<void>();
      final watching = directory.watch().listen(
        (event) {
          if (event.path == marker.path && !ready.isCompleted) ready.complete();
        },
        onError: (Object error, StackTrace stack) {
          if (!ready.isCompleted) ready.completeError(error, stack);
        },
      );
      Process? child;
      Future<Process>? spawning;
      Future<String?>? opening;
      var exited = false;
      MultiWindowService.debugLinuxProcessExitTimeout = const Duration(
        milliseconds: 500,
      );
      MultiWindowService.debugLinuxProcessStarter = (_, _) async {
        final starting = Process.start('/bin/sh', [
          '-c',
          r'''
set -e
trap '' TERM
mkfifo "$1"
exec 3<> "$1"
IFS= read -r token
: > "$2"
IFS= read -r blocked <&3
''',
          'panel-cleanup-test',
          '${directory.path}/hold',
          marker.path,
        ]);
        spawning = starting;
        final process = await starting;
        child = process;
        process.exitCode.then((_) {
          exited = true;
        });
        return process;
      };

      try {
        opening = open();
        // The marker follows TERM-ignore setup and receipt of the host token,
        // so the service owns a live child before closing it. The FIFO read
        // blocks without a timer loop or any descendant process left running.
        await ready.future.timeout(_deadline);
        expect(exited, isFalse);
        expect(MultiWindowService.isOpen(DetachedPanel.ai), isTrue);

        await MultiWindowService.closePanel(DetachedPanel.ai)
            .timeout(_deadline);

        expect(
          await child!.exitCode.timeout(_deadline),
          -ProcessSignal.sigkill.signalNumber,
        );
        expect(await opening.timeout(_deadline), isNull);
        expect(MultiWindowService.isOpen(DetachedPanel.ai), isFalse);
      } finally {
        try {
          final process = child ?? await spawning?.timeout(_deadline);
          if (process != null) {
            if (!exited) process.kill(ProcessSignal.sigkill);
            await process.exitCode.timeout(_deadline);
          }
        } finally {
          try {
            await MultiWindowService.closeAll().timeout(_deadline);
            await opening?.timeout(_deadline);
          } finally {
            await watching.cancel();
            await directory.delete(recursive: true);
          }
        }
      }
    });

    test('startup abort reaps a child that ignores TERM', () async {
      final child = launch();
      child.process.stdinUnavailable = true;

      expect(await open().timeout(_deadline), isNull);
      expect(await child.process.exitCode, 137);
      expect(child.process.signals, [
        ProcessSignal.sigterm,
        ProcessSignal.sigkill,
      ]);
      await MultiWindowService.closeAll().timeout(_deadline);
      expect(child.process.signals, hasLength(2));
    });

    test(
      'exit observation and signal failures keep the child for retry',
      () async {
        final child = launch();
        child.process.stdinUnavailable = true;
        child.process.exitFailure = StateError('Cannot observe exit yet');
        child.process.throwSignals = true;

        expect(await open().timeout(_deadline), isNull);
        expect(child.process.exited.isCompleted, isFalse);
        expect(child.process.signals, [
          ProcessSignal.sigterm,
          ProcessSignal.sigkill,
        ]);

        child.process.exitFailure = null;
        child.process.throwSignals = false;
        await MultiWindowService.closeAll().timeout(_deadline);
        expect(await child.process.exitCode, 137);
        expect(child.process.signals, [
          ProcessSignal.sigterm,
          ProcessSignal.sigkill,
          ProcessSignal.sigterm,
          ProcessSignal.sigkill,
        ]);
      },
    );

    for (final closeAll in [false, true]) {
      test(
        '${closeAll ? 'closeAll' : 'closePanel'} during Process.start reaps only the late child',
        () async {
          final retired = launch(held: true);
          final oldOpening = open();
          await retired.started.future.timeout(_deadline);
          if (closeAll) {
            await MultiWindowService.closeAll().timeout(_deadline);
          } else {
            await MultiWindowService.closePanel(DetachedPanel.ai)
                .timeout(_deadline);
          }
          expect(MultiWindowService.isOpen(DetachedPanel.ai), isFalse);

          final replacement = launch();
          final newOpening = open();
          final peer = await connect(replacement, exitOnClose: true);
          expect(await newOpening.timeout(_deadline), DetachedPanel.ai.id);
          retired.release();
          expect(await oldOpening.timeout(_deadline), isNull);

          expect(await retired.process.exitCode, 137);
          expect(retired.process.signals, [
            ProcessSignal.sigterm,
            ProcessSignal.sigkill,
          ]);
          expect(replacement.process.signals, isEmpty);
          expect(MultiWindowService.isOpen(DetachedPanel.ai), isTrue);
          expect(host.gone, isEmpty);
          expect(
            await peer.connection.invoke(PanelMethod.refresh, {
              'panel': DetachedPanel.ai.id,
            }, _deadline),
            {'panel': DetachedPanel.ai.id},
          );
        },
      );
    }

    test(
      'overlapping close and closeAll share the same reaping pass',
      () async {
        final child = launch();
        child.process.exitOnKill = false;
        final opening = open();
        final peer = await connect(child);
        expect(await opening.timeout(_deadline), DetachedPanel.ai.id);
        final closing = MultiWindowService.closePanel(DetachedPanel.ai);
        await child.process.killRequested.future.timeout(_deadline);
        final closingAll = MultiWindowService.closeAll();

        child.process.finish(137);
        await Future.wait([closing, closingAll]).timeout(_deadline);
        await peer.closed.future.timeout(_deadline);

        expect(child.process.signals, [
          ProcessSignal.sigterm,
          ProcessSignal.sigkill,
        ]);
        expect(MultiWindowService.debugLinuxSocketPath, isNull);
      },
    );

    test(
      'unexpected IPC disconnect also reaps a TERM-resistant child',
      () async {
        final child = launch();
        final opening = open();
        final peer = await connect(child);
        expect(await opening.timeout(_deadline), DetachedPanel.ai.id);

        await peer.connection.close();
        expect(await child.process.exited.future.timeout(_deadline), 137);
        expect(child.process.signals, [
          ProcessSignal.sigterm,
          ProcessSignal.sigkill,
        ]);
        expect(host.gone, [DetachedPanel.ai]);
        expect(MultiWindowService.isOpen(DetachedPanel.ai), isFalse);
      },
    );
  }, skip: !Platform.isLinux);
}
