import 'dart:async';

import 'package:ffmpegpp_gui/pages/detached_window_page.dart';
import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:flutter_test/flutter_test.dart';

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
