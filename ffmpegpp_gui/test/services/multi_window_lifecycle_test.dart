import 'dart:async';

import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _desktopChannel = MethodChannel('mixin.one/desktop_multi_window');
const _windowChannels = MethodChannel(
  'mixin.one/desktop_multi_window/channels',
);

class _SnapshotDelegate implements PanelHostDelegate {
  Map<String, dynamic> snapshot = const <String, dynamic>{};
  final gone = <DetachedPanel>[];

  @override
  Future<dynamic> onPanelRequest(
    String method,
    Map<String, dynamic> args,
  ) async => null;

  @override
  Map<String, dynamic> panelSnapshot(DetachedPanel panel) => snapshot;

  @override
  void onPanelWindowGone(DetachedPanel panel) => gone.add(panel);
}

Future<void> _notifyClosed(DetachedPanel panel, {String? windowId}) async {
  const codec = StandardMethodCodec();
  var replied = false;
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        _windowChannels.name,
        codec.encodeMethodCall(
          MethodCall('methodCall', {
            'channel': kPanelHostChannel,
            'method': PanelMethod.closed,
            'arguments': {'panel': panel.id, 'windowId': ?windowId},
          }),
        ),
        (data) {
          expect(codec.decodeEnvelope(data!), isNull);
          replied = true;
        },
      );
  expect(replied, isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    MultiWindowService.resetForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_desktopChannel, null)
      ..setMockMethodCallHandler(_windowChannels, null);
  });

  test('desktop multi-window args identify panels before plugin lookup', () {
    final arguments = const DetachedWindowArgs(
      panel: DetachedPanel.props,
      lang: 'en',
      width: 420,
      height: 720,
    ).encode();

    expect(
      MultiWindowService.isDesktopWindowEntrypoint([
        MultiWindowService.desktopWindowEntrypoint,
        'window-123',
        arguments,
      ]),
      isTrue,
    );
    final parsed = MultiWindowService.panelArgsFromEntrypoint([
      MultiWindowService.desktopWindowEntrypoint,
      'window-123',
      arguments,
    ]);
    expect(parsed?.panel, DetachedPanel.props);
    expect(parsed?.lang, 'en');
    expect(parsed?.width, 420);
    expect(parsed?.height, 720);
    expect(MultiWindowService.panelArgsFromEntrypoint(const []), isNull);
  });

  test('malformed desktop child entrypoint remains distinguishable', () {
    const arguments = <String>['multi_window', 'window-123'];

    expect(MultiWindowService.isDesktopWindowEntrypoint(arguments), isTrue);
    expect(MultiWindowService.panelArgsFromEntrypoint(arguments), isNull);
  });

  test(
    'reopening a parked window reactivates it with the latest snapshot',
    () async {
      final calls = <MethodCall>[];
      final createdIds = <String>['panel-window'];
      final delegate = _SnapshotDelegate()..snapshot = {'revision': 1};
      var createIndex = 0;
      MultiWindowService.debugIsLinux = false;
      MultiWindowService.delegate = delegate;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(_desktopChannel, (call) async {
          calls.add(call);
          if (call.method == 'createWindow') return createdIds[createIndex++];
          return null;
        })
        ..setMockMethodCallHandler(_windowChannels, (call) async {
          calls.add(call);
          return null;
        });

      const panel = DetachedPanel.elements;
      expect(
        await MultiWindowService.openPanel(panel, lang: 'en'),
        'panel-window',
      );
      await MultiWindowService.parkPanel(panel);
      delegate.snapshot = {'revision': 2};

      expect(
        await MultiWindowService.openPanel(panel, lang: 'en'),
        'panel-window',
      );

      final lifecycleCalls = calls
          .where((call) => call.method == 'invokeMethod')
          .map((call) => (call.arguments as Map)['method'])
          .toList();
      expect(lifecycleCalls, [PanelPush.suspend, PanelPush.reactivate]);
      final reactivate = calls.firstWhere(
        (call) =>
            call.method == 'invokeMethod' &&
            (call.arguments as Map)['method'] == PanelPush.reactivate,
      );
      expect((reactivate.arguments as Map)['arguments'], {'revision': 2});
      expect(calls.where((call) => call.method == 'window_hide'), hasLength(1));
      expect(calls.where((call) => call.method == 'window_show'), hasLength(2));
    },
  );

  test(
    'failed reactivation removes stale id and opens a fresh window',
    () async {
      final calls = <MethodCall>[];
      final createdIds = <String>['stale-window', 'replacement-window'];
      var createIndex = 0;
      var failReactivation = false;
      final delegate = _SnapshotDelegate()..snapshot = {'revision': 3};
      MultiWindowService.debugIsLinux = false;
      MultiWindowService.delegate = delegate;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(_desktopChannel, (call) async {
          calls.add(call);
          if (call.method == 'createWindow') return createdIds[createIndex++];
          return null;
        })
        ..setMockMethodCallHandler(_windowChannels, (call) async {
          calls.add(call);
          final args = call.arguments as Map;
          if (failReactivation && args['method'] == PanelPush.reactivate) {
            throw PlatformException(code: 'window_gone');
          }
          return null;
        });

      const panel = DetachedPanel.properties;
      expect(
        await MultiWindowService.openPanel(panel, lang: 'zh'),
        'stale-window',
      );
      failReactivation = true;

      expect(
        await MultiWindowService.openPanel(panel, lang: 'zh'),
        'replacement-window',
      );
      expect(
        calls.where((call) => call.method == 'createWindow'),
        hasLength(2),
      );
      expect(calls.where((call) => call.method == 'window_show'), hasLength(2));
      final close = calls.singleWhere(
        (call) =>
            call.method == 'invokeMethod' &&
            (call.arguments as Map)['method'] == PanelPush.closeWindow,
      );
      expect(
        (close.arguments as Map)['channel'],
        'mixin.one/window_controller/stale-window',
      );
      expect(
        calls.indexOf(close),
        lessThan(calls.lastIndexWhere((call) => call.method == 'createWindow')),
      );
      expect(MultiWindowService.isOpen(panel), isTrue);
    },
  );

  test('native creation errors leave the panel available for retry', () async {
    final calls = <MethodCall>[];
    var failCreate = true;
    MultiWindowService.debugIsLinux = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_desktopChannel, (call) async {
        calls.add(call);
        if (call.method == 'createWindow') {
          if (failCreate) throw PlatformException(code: 'create_failed');
          return 'retry-window';
        }
        return null;
      })
      ..setMockMethodCallHandler(_windowChannels, (call) async {
        calls.add(call);
        return null;
      });

    const panel = DetachedPanel.elements;
    expect(await MultiWindowService.openPanel(panel, lang: 'en'), isNull);
    expect(MultiWindowService.isOpen(panel), isFalse);
    expect(calls.where((call) => call.method == 'window_show'), isEmpty);
    failCreate = false;
    expect(
      await MultiWindowService.openPanel(panel, lang: 'en'),
      'retry-window',
    );
    expect(MultiWindowService.isOpen(panel), isTrue);
  });

  test('show failure closes the created window before a later retry', () async {
    final calls = <MethodCall>[];
    var createIndex = 0;
    var failShow = true;
    MultiWindowService.debugIsLinux = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_desktopChannel, (call) async {
        calls.add(call);
        if (call.method == 'createWindow') return 'window-${createIndex++}';
        if (call.method == 'window_show' && failShow) {
          throw PlatformException(code: 'show_failed');
        }
        return null;
      })
      ..setMockMethodCallHandler(_windowChannels, (call) async {
        calls.add(call);
        return null;
      });

    const panel = DetachedPanel.properties;
    expect(await MultiWindowService.openPanel(panel, lang: 'en'), isNull);
    expect(MultiWindowService.isOpen(panel), isFalse);
    final close = calls.singleWhere(
      (call) =>
          call.method == 'invokeMethod' &&
          (call.arguments as Map)['method'] == PanelPush.closeWindow,
    );
    expect(
      (close.arguments as Map)['channel'],
      'mixin.one/window_controller/window-0',
    );
    failShow = false;
    expect(await MultiWindowService.openPanel(panel, lang: 'en'), 'window-1');
    expect(MultiWindowService.isOpen(panel), isTrue);
  });

  test(
    'failed close requests are retried when the editor shuts down',
    () async {
      final closeChannels = <String>[];
      var failClose = true;
      MultiWindowService.debugIsLinux = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(_desktopChannel, (call) async {
          if (call.method == 'createWindow') return 'unshown-window';
          if (call.method == 'window_show') {
            throw PlatformException(code: 'show_failed');
          }
          return null;
        })
        ..setMockMethodCallHandler(_windowChannels, (call) async {
          final args = call.arguments as Map;
          if (args['method'] == PanelPush.closeWindow) {
            closeChannels.add(args['channel'] as String);
            if (failClose) throw PlatformException(code: 'not_ready');
          }
          return null;
        });

      const panel = DetachedPanel.properties;
      expect(await MultiWindowService.openPanel(panel, lang: 'en'), isNull);
      expect(MultiWindowService.isOpen(panel), isFalse);
      expect(closeChannels, ['mixin.one/window_controller/unshown-window']);
      failClose = false;
      await MultiWindowService.closeAll();
      expect(closeChannels, [
        'mixin.one/window_controller/unshown-window',
        'mixin.one/window_controller/unshown-window',
      ]);
      await MultiWindowService.closeAll();
      expect(closeChannels, hasLength(2));
    },
  );

  testWidgets('late closure of an old window leaves its replacement open', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    var createIndex = 0;
    final host = _SnapshotDelegate();
    MultiWindowService.debugIsLinux = false;
    MultiWindowService.delegate = host;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_desktopChannel, (call) async {
        calls.add(call);
        if (call.method == 'createWindow') return 'window-${createIndex++}';
        return null;
      })
      ..setMockMethodCallHandler(_windowChannels, (call) async {
        calls.add(call);
        return null;
      });
    await MultiWindowService.installHost();
    const panel = DetachedPanel.elements;
    expect(await MultiWindowService.openPanel(panel, lang: 'en'), 'window-0');
    final closing = MultiWindowService.closePanel(
      panel,
      delay: const Duration(milliseconds: 80),
    );
    expect(MultiWindowService.isOpen(panel), isFalse);
    expect(await MultiWindowService.openPanel(panel, lang: 'en'), 'window-1');

    await _notifyClosed(panel);
    expect(MultiWindowService.isOpen(panel), isTrue);
    expect(host.gone, isEmpty);
    await tester.pump(const Duration(milliseconds: 80));
    await closing;
    final close = calls.singleWhere(
      (call) =>
          call.method == 'invokeMethod' &&
          (call.arguments as Map)['method'] == PanelPush.closeWindow,
    );
    expect(
      (close.arguments as Map)['channel'],
      'mixin.one/window_controller/window-0',
    );
    expect(MultiWindowService.isOpen(panel), isTrue);
    expect(await MultiWindowService.openPanel(panel, lang: 'en'), 'window-1');
    expect(createIndex, 2);

    await _notifyClosed(panel, windowId: 'window-0');
    expect(MultiWindowService.isOpen(panel), isTrue);
    expect(host.gone, isEmpty);
    await _notifyClosed(panel, windowId: 'window-1');
    expect(MultiWindowService.isOpen(panel), isFalse);
    expect(host.gone, [panel]);
  });

  test('reopen waits for a pending park before showing the window', () async {
    final events = <String>[];
    final suspended = Completer<void>();
    MultiWindowService.debugIsLinux = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_desktopChannel, (call) async {
        if (call.method == 'createWindow') return 'parked-window';
        events.add(call.method);
        return null;
      })
      ..setMockMethodCallHandler(_windowChannels, (call) async {
        final method = (call.arguments as Map)['method'] as String;
        events.add(method);
        if (method == PanelPush.suspend) await suspended.future;
        return null;
      });
    const panel = DetachedPanel.elements;
    await MultiWindowService.openPanel(panel, lang: 'zh');
    final parking = MultiWindowService.parkPanel(panel);
    final reopening = MultiWindowService.openPanel(panel, lang: 'zh');
    suspended.complete();
    await parking;
    expect(await reopening, 'parked-window');
    expect(events, [
      'window_show',
      PanelPush.suspend,
      'window_hide',
      PanelPush.reactivate,
      'window_show',
    ]);
  });

  test('concurrent shutdown requests close each window only once', () async {
    final response = Completer<void>();
    var closes = 0;
    MultiWindowService.debugIsLinux = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_desktopChannel, (call) async {
        if (call.method == 'createWindow') return 'closing-window';
        return null;
      })
      ..setMockMethodCallHandler(_windowChannels, (call) async {
        if ((call.arguments as Map)['method'] == PanelPush.closeWindow) {
          closes++;
          await response.future;
        }
        return null;
      });
    const panel = DetachedPanel.elements;
    await MultiWindowService.openPanel(panel, lang: 'zh');
    final first = MultiWindowService.closePanel(panel);
    final second = MultiWindowService.closeAll();
    response.complete();
    await Future.wait([first, second]);
    expect(closes, 1);
  });

  testWidgets('shutdown consumes an already scheduled delayed close', (
    tester,
  ) async {
    var closes = 0;
    MultiWindowService.debugIsLinux = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_desktopChannel, (call) async {
        if (call.method == 'createWindow') return 'delayed-window';
        return null;
      })
      ..setMockMethodCallHandler(_windowChannels, (call) async {
        if ((call.arguments as Map)['method'] == PanelPush.closeWindow)
          closes++;
        return null;
      });
    const panel = DetachedPanel.elements;
    await MultiWindowService.openPanel(panel, lang: 'zh');
    final scheduled = MultiWindowService.closePanel(
      panel,
      delay: const Duration(milliseconds: 80),
    );
    await MultiWindowService.closeAll();
    await tester.pump(const Duration(milliseconds: 80));
    await scheduled;
    expect(closes, 1);
  });

  test('closed notifications identify the actual sending window', () async {
    Map? sent;
    MultiWindowService.debugIsLinux = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_desktopChannel, (call) async {
        if (call.method == 'getWindowDefinition') {
          return {'windowId': 'guest-window', 'windowArgument': ''};
        }
        return null;
      })
      ..setMockMethodCallHandler(_windowChannels, (call) async {
        if (call.method == 'invokeMethod') sent = call.arguments as Map;
        return null;
      });
    await MultiWindowService.invokeHost(PanelMethod.closed, {
      'panel': DetachedPanel.elements.id,
      'windowId': 'outdated-window',
    });
    expect(sent?['method'], PanelMethod.closed);
    expect(sent?['arguments'], {
      'panel': DetachedPanel.elements.id,
      'windowId': 'guest-window',
    });
  });
}
