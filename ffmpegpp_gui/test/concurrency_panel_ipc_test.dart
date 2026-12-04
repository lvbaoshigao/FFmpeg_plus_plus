import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/services/panel_process_ipc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'incoming stalled requests cannot exceed the IPC concurrency budget',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final accepting = server.first;
      final sender = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      final receiver = PanelProcessIpc(await accepting);
      final closed = Completer<void>();
      final release = Completer<void>();
      var started = 0;
      receiver.onClosed = () {
        if (!closed.isCompleted) closed.complete();
      };
      receiver.onRequest = (_, _) async {
        started++;
        await release.future;
        return true;
      };
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        sender.destroy();
        await receiver.close();
        await server.close();
      });
      // One network write makes the admission decision independent of event timing.
      sender.write(
        [
          for (var id = 0; id <= PanelProcessIpc.maxConcurrentRequests; id++)
            jsonEncode({
              'id': id,
              'method': 'blocked',
              'args': <String, dynamic>{},
            }),
          '',
        ].join('\n'),
      );
      await sender.flush();
      await closed.future.timeout(const Duration(seconds: 5));
      expect(started, PanelProcessIpc.maxConcurrentRequests);
      release.complete();
    },
  );
}
