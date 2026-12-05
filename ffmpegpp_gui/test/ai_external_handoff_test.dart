import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _desktopChannel = MethodChannel('mixin.one/desktop_multi_window');
const _windowChannels = MethodChannel(
  'mixin.one/desktop_multi_window/channels',
);
const _windowManager = MethodChannel('window_manager');

Future<dynamic> _fromPanel(
  String method, [
  Map<String, dynamic> arguments = const {},
]) async {
  const codec = StandardMethodCodec();
  dynamic result;
  var replied = false;
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        _windowChannels.name,
        codec.encodeMethodCall(
          MethodCall('methodCall', {
            'channel': kPanelHostChannel,
            'method': method,
            'arguments': {'panel': DetachedPanel.ai.id, ...arguments},
          }),
        ),
        (data) {
          result = codec.decodeEnvelope(data!);
          replied = true;
        },
      );
  expect(replied, isTrue);
  return result;
}

List<dynamic> _sessionOf(dynamic snapshot) =>
    ((snapshot as Map)['ai'] as Map)['session'] as List;

Future<void> _openDrawer(WidgetTester tester) async {
  final handle = find.byKey(const ValueKey('ai-drawer-toggle'));
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: tester.getCenter(handle));
  await mouse.moveTo(tester.getCenter(handle));
  await tester.pump();
  await tester.tap(handle);
  await mouse.removePointer();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppState state;
  late List<MethodCall> nativeCalls;

  setUp(() async {
    debugIsMobilePlatformOverride = false;
    MultiWindowService.debugIsLinux = false;
    state = AppState();
    state.config
      ..language = 'en'
      ..aiEnabled = true
      ..aiAutoTitle = false
      ..cardStyle = 'gray'
      ..menuStyle = 'gray'
      ..pillStyle = 'gray';
    nativeCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_windowManager, (call) async {
        if (call.method == 'isMaximized') return false;
        return null;
      })
      ..setMockMethodCallHandler(_desktopChannel, (call) async {
        nativeCalls.add(call);
        if (call.method == 'createWindow') return 'ai-window';
        return null;
      })
      ..setMockMethodCallHandler(_windowChannels, (call) async => null);
    await MultiWindowService.installHost();
  });

  tearDown(() async {
    await MultiWindowService.closeAll();
    MultiWindowService.resetForTesting();
    debugIsMobilePlatformOverride = null;
    state.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_windowManager, null)
      ..setMockMethodCallHandler(_desktopChannel, null)
      ..setMockMethodCallHandler(_windowChannels, null);
  });

  testWidgets('external handoff releases the panel and uses returned messages', (
    tester,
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
    await tester.pump(const Duration(milliseconds: 250));
    expect(MultiWindowService.delegate, isNotNull);
    expect(find.byType(AiPanelView, skipOffstage: false), findsNothing);

    await _openDrawer(tester);
    final original = tester.state(find.byType(AiPanelView));
    final key =
        tester.widget<AiPanelView>(find.byType(AiPanelView)).key! as GlobalKey;
    final initialMessages = <Map<String, dynamic>>[
      {'role': 'user', 'content': 'Keep this workflow'},
      {
        'role': 'assistant',
        'content': 'The original response',
        'in': 12,
        'out': 34,
      },
    ];
    (original as AiPanelApi).importMessages(initialMessages);
    await tester.pump();

    // An ordinary hide retains the mounted session and its draft.
    await tester.enterText(
      find.byKey(const ValueKey('ai-chat-input')),
      'unsent draft',
    );
    tester.widget<AiPanelView>(find.byType(AiPanelView)).onCollapseRequested!();
    await tester.pump();
    expect(find.byType(AiPanelView), findsNothing);
    expect(key.currentState, same(original));
    expect(_sessionOf(await _fromPanel(PanelMethod.refresh)), initialMessages);
    await _openDrawer(tester);
    expect(tester.state(find.byType(AiPanelView)), same(original));
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('ai-chat-input')))
          .controller!
          .text,
      'unsent draft',
    );

    tester.widget<AiPanelView>(find.byType(AiPanelView)).onFloatOut!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      nativeCalls.where((call) => call.method == 'createWindow'),
      hasLength(1),
    );
    expect(MultiWindowService.isOpen(DetachedPanel.ai), isTrue);
    expect(find.byType(AiPanelView, skipOffstage: false), findsNothing);
    expect(original.mounted, isFalse);
    expect(key.currentState, isNull);
    expect(_sessionOf(await _fromPanel(PanelMethod.ready)), initialMessages);

    final returnedMessages = <Map<String, dynamic>>[
      ...initialMessages,
      {'role': 'user', 'content': 'Continue in the external window'},
      {'role': 'assistant', 'content': 'The external response', 'out': 56},
    ];
    expect(
      await _fromPanel(PanelMethod.dockBack, {'messages': returnedMessages}),
      isTrue,
    );
    // Before the next frame remounts the panel, a stale State handle would
    // export the old messages instead of the updated handoff cache.
    expect(key.currentState, isNull);
    expect(_sessionOf(await _fromPanel(PanelMethod.refresh)), returnedMessages);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    final restored = tester.state(find.byType(AiPanelView));
    expect(restored, isNot(same(original)));
    expect(key.currentState, same(restored));
    expect((restored as AiPanelApi).exportMessages(), returnedMessages);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 600));
    expect(key.currentState, isNull);
    expect(MultiWindowService.delegate, isNull);
    expect(tester.takeException(), isNull);
  });
}
