import 'dart:async';

import 'package:ffmpegpp_gui/pages/detached_window_page.dart';
import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('closing a panel ignores its pending initial snapshot', () async {
    final snapshot = Completer<Map<String, dynamic>>();
    final store = PanelWindowStore(
      const DetachedWindowArgs(panel: DetachedPanel.properties),
      send: (method, [args]) => snapshot.future,
    );
    final bootstrap = store.bootstrap();
    store.dispose();
    snapshot.complete(<String, dynamic>{});
    await expectLater(bootstrap, completes);
    expect(store.ready, isFalse);
  });

  test('closed panels ignore already queued host pushes', () async {
    final store = PanelWindowStore(
      const DetachedWindowArgs(panel: DetachedPanel.properties),
      send: (method, [args]) async => null,
    );
    store.dispose();
    expect(() => store.hydrate(<String, dynamic>{}), returnsNormally);
    await expectLater(
      store.onPush(PanelPush.snapshot, <String, dynamic>{}),
      completes,
    );
  });

  testWidgets('duplicate close pushes schedule native close only once', (
    tester,
  ) async {
    var closes = 0;
    final store =
        PanelWindowStore(
            const DetachedWindowArgs(panel: DetachedPanel.properties),
            send: (method, [args]) async => null,
          )
          ..closeRequested = () async {
            closes++;
          };
    await store.onPush(PanelPush.closeWindow, {});
    await store.onPush(PanelPush.closeWindow, {});
    expect(closes, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(closes, 1);
    store.dispose();
  });

  testWidgets('dispose cancels a queued native close callback', (tester) async {
    var closes = 0;
    final store =
        PanelWindowStore(
            const DetachedWindowArgs(panel: DetachedPanel.properties),
            send: (method, [args]) async => null,
          )
          ..closeRequested = () async {
            closes++;
          };
    await store.onPush(PanelPush.closeWindow, {});
    store.dispose();
    await tester.pump(const Duration(milliseconds: 1));
    expect(closes, 0);
  });

  test('duplicate dock requests share the outstanding host response', () async {
    final response = Completer<void>();
    var requests = 0;
    final store = PanelWindowStore(
      const DetachedWindowArgs(panel: DetachedPanel.properties),
      send: (method, [args]) {
        requests++;
        return response.future;
      },
    );
    final first = store.dockBack();
    final second = store.dockBack();
    expect(requests, 1);
    response.complete();
    await Future.wait([first, second]);
    store.dispose();
    await store.dockBack();
    expect(requests, 1);
  });

  testWidgets('repeated native close events notify the host only once', (
    tester,
  ) async {
    const desktop = MethodChannel('mixin.one/desktop_multi_window');
    const channels = MethodChannel('mixin.one/desktop_multi_window/channels');
    const manager = MethodChannel('window_manager');
    final dockResponse = Completer<void>();
    var dockRequests = 0;
    MultiWindowService.debugIsLinux = false;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger
      ..setMockMethodCallHandler(manager, (call) async => null)
      ..setMockMethodCallHandler(desktop, (call) async {
        if (call.method == 'getWindowDefinition') {
          return {'windowId': 'guest', 'windowArgument': ''};
        }
        return null;
      })
      ..setMockMethodCallHandler(channels, (call) async {
        final args = call.arguments as Map;
        if (args['method'] == PanelMethod.dockBack) {
          dockRequests++;
          await dockResponse.future;
        }
        return null;
      });
    addTearDown(() {
      MultiWindowService.resetForTesting();
      messenger
        ..setMockMethodCallHandler(manager, null)
        ..setMockMethodCallHandler(desktop, null)
        ..setMockMethodCallHandler(channels, null);
    });
    await tester.pumpWidget(
      const DetachedPanelApp(
        args: DetachedWindowArgs(panel: DetachedPanel.properties),
      ),
    );
    await tester.pump();
    final listener =
        tester.state(find.byType(DetachedPanelApp)) as WindowListener;
    listener.onWindowClose();
    listener.onWindowClose();
    await tester.pump();
    expect(dockRequests, 1);
    dockResponse.complete();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('split element and property panels round-trip window arguments', () {
    for (final panel in [DetachedPanel.elements, DetachedPanel.properties]) {
      final args = DetachedWindowArgs(
        panel: panel,
        lang: 'en',
        width: 360,
        height: 780,
      );

      final decoded = DetachedWindowArgs.tryParse(args.encode());
      expect(decoded?.panel, panel);
      expect(decoded?.lang, 'en');
      expect(decoded?.width, 360);
      expect(decoded?.height, 780);
      expect(DetachedPanel.fromId(panel.id), panel);
    }

    expect(DetachedPanel.fromId('props'), DetachedPanel.props);
  });
}
