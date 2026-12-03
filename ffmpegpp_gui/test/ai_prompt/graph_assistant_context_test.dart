import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_strings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

AiPanelView _panel() => AiPanelView(
  strings: AppStrings.en,
  existingNodes: const [],
  existingConnections: const [],
  startExpanded: true,
  hideHeader: true,
  onApplyGraph: (_, _) {},
  onMergeGraph: (_, _) {},
  onModifyNodeParams: (_, _) => true,
  onClearAll: () {},
  onUndo: () {},
  onRedo: () {},
  onSave: () {},
  onAddNode: (_, _, _) => 'node',
  onAddGate: (_, _, _) => 'gate',
  onSetGateParams: (_, _) => true,
  onDeleteNode: (_) {},
  onConnectNodes: (_, _) => true,
  onDisconnectNodes: (_) => true,
  onCancelTasks: () {},
);

Future<void> _mount(WidgetTester tester, AppState state) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(home: Scaffold(body: _panel())),
    ),
  );
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('ai-chat-input')),
    'Inspect the canvas',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  testWidgets(
    'small model context override is honored before sending a request',
    (tester) async {
      final state = AppState();
      addTearDown(state.dispose);
      state.config
        ..aiApiKey = 'configured-key'
        ..aiAutoTitle = false
        ..cardStyle = 'gray'
        ..aiProfiles = [
          AiProfile(
            id: 'context',
            model: 'context-model',
            apiKey: 'configured-key',
            contextWindow: 128000,
            maxTokens: 256,
            models: [AiModelEntry(id: 'context-model', contextWindow: 512)],
          ),
        ]
        ..activeAiProfileId = 'context';
      await _mount(tester, state);
      tester
          .widget<TextField>(find.byKey(const ValueKey('ai-chat-input')))
          .onSubmitted!('Inspect the canvas');
      await tester.pumpAndSettle();
      expect(
        find.text(
          'The prompt and attachments exceed the available model context. Shorten the message or remove attachments.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    },
  );

  testWidgets(
    'larger model context overrides small provider context and preserves custom prompt',
    (tester) async {
      late HttpServer server;
      Map<String, dynamic>? requestBody;
      late Completer<void> received;
      await tester.runAsync(() async {
        // The completion future must belong to the real IO zone, not FakeAsync.
        received = Completer<void>();
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((request) async {
          requestBody =
              jsonDecode(await utf8.decoder.bind(request).join())
                  as Map<String, dynamic>;
          if (!received.isCompleted) received.complete();
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
          );
          request.response.write(
            'data: {"choices":[{"delta":{"content":"Inspected"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n',
          );
          await request.response.close();
        });
      });
      addTearDown(() => server.close(force: true));
      final state = AppState();
      addTearDown(state.dispose);
      const custom = 'Keep this custom prompt verbatim.  ';
      state.config
        ..aiAutoTitle = false
        ..aiApiKey = 'configured-key'
        ..aiSystemPrompt = custom
        ..cardStyle = 'gray'
        ..aiProfiles = [
          AiProfile(
            id: 'context',
            model: 'context-model',
            apiUrl: 'http://127.0.0.1:${server.port}/v1/chat/completions',
            apiKey: 'configured-key',
            contextWindow: 512,
            maxTokens: 256,
            models: [AiModelEntry(id: 'context-model', contextWindow: 32000)],
          ),
        ]
        ..activeAiProfileId = 'context';
      await _mount(tester, state);
      await tester.runAsync(() async {
        tester
            .widget<TextField>(find.byKey(const ValueKey('ai-chat-input')))
            .onSubmitted!('Inspect the canvas');
        await received.future.timeout(const Duration(seconds: 10));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();
      expect(requestBody?['model'], 'context-model');
      final messages = requestBody!['messages'] as List;
      final system = messages.whereType<Map>().firstWhere(
        (message) => message['role'] == 'system',
      )['content'];
      expect(system, startsWith('$custom\n\nYou are FFmpeg++ Graph Assistant'));
      expect(system, contains('Current canvas state:'));
      expect(system, isNot(contains('__TOOLS__')));
      expect(state.config.aiSystemPrompt, custom);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    },
  );
}
