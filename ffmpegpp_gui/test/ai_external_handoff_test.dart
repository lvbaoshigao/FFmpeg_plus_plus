import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/ai_chat_history.dart';
import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _localMessages = <Map<String, dynamic>>[
  {'role': 'user', 'content': 'Local prompt'},
  {'role': 'assistant', 'content': 'Local answer', 'in': 11, 'out': 3},
];
const _externalMessages = <Map<String, dynamic>>[
  ..._localMessages,
  {'role': 'assistant', 'content': 'Updated in external window'},
];
const _draft = 'Unsent local draft';

Finder get _input => find.byKey(const ValueKey('ai-chat-input'));

List<dynamic> _snapshotSession() =>
    (MultiWindowService.delegate!.panelSnapshot(DetachedPanel.ai)['ai']
            as Map)['session']
        as List;

Future<State<AiPanelView>> _mountAndOpen(
  WidgetTester tester,
  AppState state,
) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: AppTheme.dark(glassEffect: 'none'),
        home: PipelineEditorPage(
          video: VideoFile(id: 'ai-external-handoff', filename: 'Template'),
          onSave: (_) {},
        ),
      ),
    ),
  );
  await tester.pump();
  final handle = find.byKey(const ValueKey('ai-drawer-toggle'));
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: tester.getCenter(handle));
  await mouse.moveTo(tester.getCenter(handle));
  await tester.pump();
  await tester.tap(handle);
  await mouse.removePointer();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  final session = tester.state<State<AiPanelView>>(find.byType(AiPanelView));
  (session as AiPanelApi).importMessages(_localMessages);
  await tester.pump();
  await tester.enterText(_input, _draft);
  await tester.pump();
  expect(_snapshotSession(), _localMessages);
  return session;
}

Future<State<AiPanelView>> _startNewChatAfterExternalReturn(
  WidgetTester tester,
  AppState state,
) async {
  MultiWindowService.debugOpenPanelOverride = (
    panel,
    lang,
    width,
    height,
  ) async => 'test-ai-window';
  final oldSession = await _mountAndOpen(tester, state);
  tester.widget<AiPanelView>(find.byType(AiPanelView)).onFloatOut!();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  expect(oldSession.mounted, isFalse);
  expect(_snapshotSession(), _localMessages);

  // Leave a nonempty host cache before clearing the returned conversation.
  expect(
    await MultiWindowService.delegate!.onPanelRequest(PanelMethod.dockBack, {
      'panel': DetachedPanel.ai.id,
      'messages': _externalMessages,
    }),
    isTrue,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  final session = tester.state<State<AiPanelView>>(find.byType(AiPanelView));
  expect((session as AiPanelApi).exportMessages(), _externalMessages);

  await tester.tap(find.byTooltip('Chat actions'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('New chat'));
  await tester.pumpAndSettle();
  expect(tester.state(find.byType(AiPanelView)), same(session));
  expect((session as AiPanelApi).exportMessages(), isEmpty);
  expect(tester.widget<TextField>(_input).controller!.text, isEmpty);
  expect(_snapshotSession(), isEmpty);
  return session;
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 600));
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const windowChannel = MethodChannel('window_manager');
  late AppState state;
  late Directory historyDirectory;
  var nextTest = 0;

  setUpAll(() async {
    historyDirectory = await Directory.systemTemp.createTemp(
      'ai-handoff-tests-',
    );
  });
  tearDownAll(() async {
    // Keep late callbacks inside this suite's temporary root.
    await historyDirectory.delete(recursive: true);
  });
  setUp(() {
    final history = Directory(
      '${historyDirectory.path}/test_${nextTest++}/ai_history',
    );
    history.createSync(recursive: true);
    AiChatHistory.directoryOverride = history;
    MultiWindowService.resetForTesting();
    debugIsMobilePlatformOverride = false;
    state = AppState();
    state.config
      ..language = 'en'
      ..aiEnabled = true
      ..aiAutoTitle = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (call) async {
          if (call.method == 'isMaximized') return false;
          return null;
        });
  });

  tearDown(() {
    MultiWindowService.resetForTesting();
    debugIsMobilePlatformOverride = null;
    state.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
  });

  testWidgets('external handoff uses updated session cache before docking', (
    tester,
  ) async {
    final openedPanels = <DetachedPanel>[];
    final handedOff = <List<dynamic>>[];
    MultiWindowService.debugOpenPanelOverride =
        (panel, lang, width, height) async {
          openedPanels.add(panel);
          handedOff.add(_snapshotSession());
          return 'test-ai-window';
        };
    final oldSession = await _mountAndOpen(tester, state);
    tester.widget<AiPanelView>(find.byType(AiPanelView)).onFloatOut!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(openedPanels, [DetachedPanel.ai]);
    expect(handedOff, [_localMessages]);
    expect(oldSession.mounted, isFalse);
    expect(find.byType(AiPanelView, skipOffstage: false), findsNothing);
    expect(_snapshotSession(), _localMessages);

    // The child returns newer messages. Before the local panel mounts again,
    // snapshots must use those messages instead of the disposed panel's API.
    expect(
      await MultiWindowService.delegate!.onPanelRequest(PanelMethod.dockBack, {
        'panel': DetachedPanel.ai.id,
        'messages': _externalMessages,
      }),
      isTrue,
    );
    expect(find.byType(AiPanelView, skipOffstage: false), findsNothing);
    expect(_snapshotSession(), _externalMessages);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final restored = tester.state(find.byType(AiPanelView));
    expect(restored, isNot(same(oldSession)));
    expect((restored as AiPanelApi).exportMessages(), _externalMessages);
    expect(find.text('Updated in external window'), findsOneWidget);
    // External handoff continues to transfer messages only, not composer text.
    expect(tester.widget<TextField>(_input).controller!.text, isEmpty);
    expect(_snapshotSession(), _externalMessages);
    await _unmount(tester);
  });

  testWidgets('failed external open restores exported messages after unmount', (
    tester,
  ) async {
    final opening = Completer<String?>();
    MultiWindowService.debugOpenPanelOverride = (panel, lang, width, height) =>
        opening.future;
    final oldSession = await _mountAndOpen(tester, state);
    tester.widget<AiPanelView>(find.byType(AiPanelView)).onFloatOut!();
    await tester.pump();
    expect(oldSession.mounted, isFalse);
    expect(find.byType(AiPanelView, skipOffstage: false), findsNothing);
    expect(_snapshotSession(), _localMessages);

    opening.complete(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    final restored = tester.state(find.byType(AiPanelView));
    expect(restored, isNot(same(oldSession)));
    expect((restored as AiPanelApi).exportMessages(), _localMessages);
    expect(tester.widget<TextField>(_input).controller!.text, isEmpty);
    (restored as AiPanelApi).importMessages(_externalMessages);
    await tester.pump();
    expect(_snapshotSession(), _externalMessages);
    await _unmount(tester);
  });

  testWidgets('new chat stays empty across external handoff and docking', (
    tester,
  ) async {
    final opening = Completer<String?>();
    try {
      final emptySession = await _startNewChatAfterExternalReturn(
        tester,
        state,
      );
      MultiWindowService.debugOpenPanelOverride = (
        panel,
        lang,
        width,
        height,
      ) => opening.future;
      tester.widget<AiPanelView>(find.byType(AiPanelView)).onFloatOut!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // No live API remains: the host must now export its empty cached session.
      expect(emptySession.mounted, isFalse);
      expect(find.byType(AiPanelView, skipOffstage: false), findsNothing);
      expect(_snapshotSession(), isEmpty);
      opening.complete('test-empty-ai-window');
      await tester.pump();
      expect(_snapshotSession(), isEmpty);

      expect(
        await MultiWindowService.delegate!.onPanelRequest(
          PanelMethod.dockBack,
          {'panel': DetachedPanel.ai.id, 'messages': <Map<String, dynamic>>[]},
        ),
        isTrue,
      );
      expect(_snapshotSession(), isEmpty);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final restored = tester.state(find.byType(AiPanelView));
      expect(restored, isNot(same(emptySession)));
      expect((restored as AiPanelApi).exportMessages(), isEmpty);
      expect(find.text('Local prompt'), findsNothing);
      expect(find.text('Updated in external window'), findsNothing);
      expect(tester.widget<TextField>(_input).controller!.text, isEmpty);
      expect(_snapshotSession(), isEmpty);
    } finally {
      if (!opening.isCompleted) opening.complete(null);
      await _unmount(tester);
    }
  });

  testWidgets('delayed external open failure keeps a new chat empty', (
    tester,
  ) async {
    final opening = Completer<String?>();
    try {
      final emptySession = await _startNewChatAfterExternalReturn(
        tester,
        state,
      );
      MultiWindowService.debugOpenPanelOverride = (
        panel,
        lang,
        width,
        height,
      ) => opening.future;
      tester.widget<AiPanelView>(find.byType(AiPanelView)).onFloatOut!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(emptySession.mounted, isFalse);
      expect(find.byType(AiPanelView, skipOffstage: false), findsNothing);
      expect(_snapshotSession(), isEmpty);

      opening.complete(null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final restored = tester.state(find.byType(AiPanelView));
      expect(restored, isNot(same(emptySession)));
      expect((restored as AiPanelApi).exportMessages(), isEmpty);
      expect(find.text('Local prompt'), findsNothing);
      expect(find.text('Updated in external window'), findsNothing);
      expect(tester.widget<TextField>(_input).controller!.text, isEmpty);
      expect(_snapshotSession(), isEmpty);
    } finally {
      if (!opening.isCompleted) opening.complete(null);
      await _unmount(tester);
    }
  });

  testWidgets('immediate open failure retains the local session and draft', (
    tester,
  ) async {
    MultiWindowService.debugOpenPanelOverride = (
      panel,
      lang,
      width,
      height,
    ) async => null;
    final session = await _mountAndOpen(tester, state);
    tester.widget<AiPanelView>(find.byType(AiPanelView)).onFloatOut!();
    // Complete the failed open before any frame can remove the local panel.
    await tester.idle();
    await tester.pump();
    expect(tester.state(find.byType(AiPanelView)), same(session));
    expect(session.mounted, isTrue);
    expect(tester.widget<TextField>(_input).controller!.text, _draft);
    (session as AiPanelApi).importMessages(_externalMessages);
    await tester.pump();
    expect(_snapshotSession(), _externalMessages);
    await _unmount(tester);
  });

  testWidgets('inline float minimize and dock retain session and draft', (
    tester,
  ) async {
    final session = await _mountAndOpen(tester, state);
    tester.widget<AiPanelView>(find.byType(AiPanelView)).onInlineFloat!();
    await tester.pump();
    expect(tester.state(find.byType(AiPanelView)), same(session));
    tester.widget<AiPanelView>(find.byType(AiPanelView)).onCollapseRequested!();
    await tester.pump();
    expect(find.byType(AiPanelView), findsNothing);
    expect(
      tester.state(find.byType(AiPanelView, skipOffstage: false)),
      same(session),
    );
    expect(session.mounted, isTrue);
    await tester.tap(find.byTooltip('Expand'));
    await tester.pump();
    await tester.tap(find.byTooltip('Dock back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.state(find.byType(AiPanelView)), same(session));
    expect(tester.widget<TextField>(_input).controller!.text, _draft);
    (session as AiPanelApi).importMessages(_externalMessages);
    await tester.pump();
    expect(_snapshotSession(), _externalMessages);
    await _unmount(tester);
  });
}
