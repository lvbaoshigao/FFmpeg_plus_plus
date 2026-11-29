import 'dart:async';

import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _desktop = MethodChannel('mixin.one/desktop_multi_window');
const _channels = MethodChannel('mixin.one/desktop_multi_window/channels');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<MethodCall> calls;
  late Completer<String> creation;
  late Completer<void> started;
  setUp(() {
    calls = [];
    creation = Completer<String>();
    started = Completer<void>();
    MultiWindowService.debugIsLinux = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_desktop, (call) async {
        calls.add(call);
        if (call.method == 'createWindow') {
          if (!started.isCompleted) started.complete();
          return creation.future;
        }
        return null;
      })
      ..setMockMethodCallHandler(_channels, (call) async {
        calls.add(call);
        return null;
      });
  });
  tearDown(() {
    MultiWindowService.resetForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_desktop, null)
      ..setMockMethodCallHandler(_channels, null);
  });

  for (final closeAll in [false, true]) {
    test(
      '${closeAll ? 'editor close' : 'panel close'} cancels a pending native window creation',
      () async {
        const panel = DetachedPanel.ai;
        final opening = MultiWindowService.openPanel(panel, lang: 'en');
        await started.future;
        if (closeAll) {
          await MultiWindowService.closeAll();
        } else {
          await MultiWindowService.closePanel(panel);
        }
        creation.complete('late-window');
        expect(await opening, isNull);
        expect(MultiWindowService.isOpen(panel), isFalse);
        expect(calls.where((call) => call.method == 'window_show'), isEmpty);
        final close = calls.singleWhere(
          (call) =>
              call.method == 'invokeMethod' &&
              (call.arguments as Map)['method'] == PanelPush.closeWindow,
        );
        expect(
          (close.arguments as Map)['channel'],
          'mixin.one/window_controller/late-window',
        );
      },
    );
  }

  test(
    'concurrent opens coalesce while the native window is being created',
    () async {
      const panel = DetachedPanel.elements;
      final first = MultiWindowService.openPanel(panel, lang: 'en');
      await started.future;
      final second = MultiWindowService.openPanel(panel, lang: 'en');
      creation.complete('shared-window');
      expect(await Future.wait([first, second]), [
        'shared-window',
        'shared-window',
      ]);
      expect(
        calls.where((call) => call.method == 'createWindow'),
        hasLength(1),
      );
      expect(calls.where((call) => call.method == 'window_show'), hasLength(1));
    },
  );
}
