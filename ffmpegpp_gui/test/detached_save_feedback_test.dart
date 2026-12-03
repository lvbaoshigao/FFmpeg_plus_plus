import 'dart:async';

import 'package:ffmpegpp_gui/pages/detached_window_page.dart';
import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('detached save remains pending until the host confirms persistence', () async {
    final acknowledgement = Completer<dynamic>();
    var requests = 0;
    final store = PanelWindowStore(
      const DetachedWindowArgs(panel: DetachedPanel.ai),
      send: (method, [args]) {
        expect(method, PanelMethod.graphSave);
        requests++;
        return acknowledgement.future;
      },
    );
    addTearDown(store.dispose);
    var completed = false;
    final saving = store.saveGraph().then((_) => completed = true);
    await Future<void>.value();
    expect(requests, 1);
    expect(completed, isFalse);
    acknowledgement.complete(true);
    await saving;
    expect(completed, isTrue);
  });

  for (final response in [null, false, 'true', <String, dynamic>{'success': true}]) {
    test('detached save rejects missing or invalid acknowledgement: $response', () async {
      final store = PanelWindowStore(
        const DetachedWindowArgs(panel: DetachedPanel.ai),
        send: (method, [args]) async => response,
      );
      addTearDown(store.dispose);
      await expectLater(store.saveGraph(), throwsStateError);
    });
  }

  test('detached save propagates a host persistence failure', () async {
    final failure = StateError('disk full');
    final store = PanelWindowStore(
      const DetachedWindowArgs(panel: DetachedPanel.ai),
      send: (method, [args]) => Future.error(failure),
    );
    addTearDown(store.dispose);
    await expectLater(store.saveGraph(), throwsA(same(failure)));
  });

  test('closed detached panels cannot report a successful save', () async {
    var requests = 0;
    final store = PanelWindowStore(
      const DetachedWindowArgs(panel: DetachedPanel.ai),
      send: (method, [args]) async { requests++; return true; },
    );
    store.dispose();
    await expectLater(store.saveGraph(), throwsStateError);
    expect(requests, 0);
  });
}
