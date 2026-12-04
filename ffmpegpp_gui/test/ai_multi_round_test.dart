import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/ai_chat_history.dart';
import 'package:ffmpegpp_gui/theme/app_strings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

typedef Reply = Map<String, dynamic> Function(int round);

class _Server {
  _Server(this.server);
  final HttpServer server;
  final requests = <Map<String, dynamic>>[];
  Reply reply = (_) => {'text': 'Finished.'};
  String get url => 'http://127.0.0.1:${server.port}/v1/chat/completions';
  Future<void> handle(HttpRequest request) async {
    try {
      final body =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      requests.add(body);
      final data = reply(requests.length);
      if (body['stream'] != true) {
        request.response.headers.contentType = ContentType.json;
        final calls = data['calls'] as List? ?? [];
        request.response.write(
          jsonEncode({
            'id': 'regenerated',
            'created': 1,
            'model': 'test-model',
            'choices': [
              {
                'message': {
                  'role': 'assistant',
                  'content': data['text'] ?? '',
                  if (calls.isNotEmpty)
                    'tool_calls': [
                      for (var i = 0; i < calls.length; i++)
                        {
                          'id': 'regenerated-$i',
                          'type': 'function',
                          'function': {
                            'name': 'pipeline_tool',
                            'arguments': jsonEncode(calls[i]),
                          },
                        },
                    ],
                },
                'finish_reason': calls.isEmpty ? 'stop' : 'tool_calls',
              },
            ],
          }),
        );
        await request.response.close();
        return;
      }
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
      );
      final calls = data['calls'] as List? ?? [];
      final delta = <String, dynamic>{
        if (data['text'] != null) 'content': data['text'],
        if (calls.isNotEmpty)
          'tool_calls': [
            for (var i = 0; i < calls.length; i++)
              {
                'index': i,
                'id': 'round-${requests.length}-$i',
                'type': 'function',
                'function': {
                  'name': 'pipeline_tool',
                  'arguments': jsonEncode(calls[i]),
                },
              },
          ],
        if (data['incomplete'] == true)
          'tool_calls': [
            {
              'index': 0,
              'id': 'broken',
              'function': {
                'name': 'pipeline_tool',
                'arguments': '{"action":"add_node"',
              },
            },
          ],
      };
      request.response.write(
        'data: ${jsonEncode({
          'choices': [
            {'delta': delta, 'finish_reason': data['finish'] ?? (calls.isEmpty ? 'stop' : 'tool_calls')},
          ],
        })}\n\n',
      );
      request.response.write('data: [DONE]\n\n');
      await request.response.close();
    } on Object catch (_) {
      // Cancellation can close a request while the fixture is writing.
    }
  }
}

class _Canvas {
  final nodes = <PipelineNode>[
    PipelineNode(
      id: 'source',
      type: PipelineStepType.start,
      params: {'file_media_type': 'video'},
    ),
    PipelineNode(id: 'output', type: PipelineStepType.output),
  ];
  final connections = <PipelineConnection>[
    PipelineConnection(id: 'old', fromNodeId: 'source', toNodeId: 'output'),
  ];
  int applications = 0;
  int nextId = 0;
  AiPanelApi? api;
  AiPanelView panel() => AiPanelView(
    strings: AppStrings.en,
    existingNodes: nodes,
    existingConnections: connections,
    startExpanded: true,
    hideHeader: true,
    onApiReady: (value) => api = value,
    onApplyGraph: (updatedNodes, updatedConnections) {
      applications++;
      nodes
        ..clear()
        ..addAll(updatedNodes);
      connections
        ..clear()
        ..addAll(updatedConnections);
    },
    onMergeGraph: (newNodes, newConnections) {
      nodes.addAll(newNodes);
      connections.addAll(newConnections);
    },
    onModifyNodeParams: (id, params) {
      final node = nodes.where((n) => n.id == id).firstOrNull;
      if (node == null) return false;
      node.params.addAll(params);
      return true;
    },
    onClearAll: () {
      nodes.clear();
      connections.clear();
    },
    onUndo: () {},
    onRedo: () {},
    onSave: () {},
    onAddNode: (type, x, y) {
      final id = 'actual-${nextId++}';
      nodes.add(
        PipelineNode(
          id: id,
          type: PipelineStepType.values.byName(type),
          x: x,
          y: y,
        ),
      );
      return id;
    },
    onAddGate: (_, x, y) => 'gate',
    onSetGateParams: (_, params) => true,
    onDeleteNode: (_) {},
    onConnectNodes: (_, to) => true,
    onDisconnectNodes: (_) => true,
    onCancelTasks: () {},
  );
  List<Map<String, dynamic>> get toolResults => api!
      .exportMessages()
      .expand(
        (m) => (m['blocks'] as List? ?? []).whereType<Map<String, dynamic>>(),
      )
      .where((b) => b['type'] == 'tool_result')
      .toList();
}

Future<void> _pump(WidgetTester tester, AppState state, _Canvas canvas) async {
  tester.view.physicalSize = const Size(1200, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(home: Scaffold(body: canvas.panel())),
    ),
  );
  await tester.pump();
}

Future<void> _until(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 10),
  String Function()? diagnostics,
}) async {
  final watch = Stopwatch()..start();
  while (!done() && watch.elapsed < timeout) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(done(), true, reason: 'Timed out waiting for the AI round: ${diagnostics?.call() ?? ""}');
  expect(tester.takeException(), isNull);
}

Future<void> _send(WidgetTester tester, String message) async {
  await tester.enterText(find.byKey(const ValueKey('ai-chat-input')), message);
  await tester.pump();
  final button = find
      .descendant(
        of: find.byTooltip('Send message'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      )
      .first;
  tester.widget<FilledButton>(button).onPressed!();
  await tester.pump();
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 600));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 30)),
  );
}

Map<String, dynamic> _call(
  String action, [
  List<dynamic> arguments = const [],
]) => {'action': action, 'arguments': arguments};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late _Server server;
  late AppState state;
  late _Canvas canvas;
  late Directory history;
  setUp(() async {
    server = _Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    server.server.listen((request) => unawaited(server.handle(request)));
    state = AppState();
    canvas = _Canvas();
    state.config
      ..language = 'en'
      ..aiEnabled = true
      ..aiProvider = 'openai'
      ..aiApiKey = 'test-key'
      ..aiApiUrl = server.url
      ..aiModel = 'test-model'
      ..aiMaxTokens = 512
      ..aiContextWindow = 128000
      ..aiAutoTitle = false
      ..aiApproveMode = 'auto'
      ..aiWriteAccess = true
      ..aiAutoExecute = true
      ..aiAllowAsk = true;
    history = await Directory.systemTemp.createTemp('ai-multi-round-');
    AiChatHistory.directoryOverride = history;
  });
  tearDown(() async {
    await server.server.close(force: true);
    state.dispose();
    AiChatHistory.directoryOverride = null;
    await history.delete(recursive: true);
  });
  testWidgets(
    'atomic batch applies once and real IDs/results reach the next round',
    (tester) async {
      server.reply = (round) => round == 1
          ? {
              'calls': [
                _call('edit_graph', [
                  jsonEncode([
                    {
                      'action': 'add_node',
                      'arguments': [
                        'mediaCompress',
                        3150,
                        3000,
                        {'media_type': 'video', 'level': 'strong'},
                      ],
                      'ref': 'compress',
                    },
                    {
                      'action': 'disconnect_nodes',
                      'arguments': ['old'],
                    },
                    {
                      'action': 'connect_nodes',
                      'arguments': ['source', r'$compress'],
                    },
                    {
                      'action': 'connect_nodes',
                      'arguments': [r'$compress', 'output'],
                    },
                  ]),
                ]),
              ],
            }
          : {'text': 'Verified compression branch.'};
      await _pump(tester, state, canvas);
      await _send(tester, 'Compress while keeping the format');
      await _until(
        tester,
        () => canvas.api!.exportMessages().any(
          (m) => m['content'] == 'Verified compression branch.',
        ),
      );
      expect(canvas.applications, 1);
      expect(canvas.nodes.length, 3);
      expect(canvas.connections.length, 2);
      final actualId = canvas.nodes.last.id;
      final next = jsonEncode(server.requests[1]['messages']);
      expect(next, contains(actualId));
      expect(next, contains('validation_errors'));
      expect(next, contains('tool_call_id'));
      expect(canvas.toolResults.single['isError'], isNot(true));
      await _unmount(tester);
    },
  );
  testWidgets(
    'batch failure and missing write permission never apply a draft',
    (tester) async {
      for (final deny in [false, true]) {
        canvas = _Canvas();
        state.config.aiWriteAccess = !deny;
        server.requests.clear();
        server.reply = (round) => round == 1
            ? {
                'calls': [
                  _call('edit_graph', [
                    jsonEncode([
                      {
                        'action': 'add_node',
                        'arguments': ['clip'],
                        'ref': 'clip',
                      },
                      {
                        'action': 'connect_nodes',
                        'arguments': [r'$unknown', 'output'],
                      },
                    ]),
                  ]),
                ],
              }
            : {'text': 'Handled failure.'};
        await _pump(tester, state, canvas);
        await _send(tester, 'Add a branch');
        await _until(
          tester,
          () => canvas.toolResults.isNotEmpty && server.requests.length == 2,
        );
        expect(canvas.applications, 0);
        expect(canvas.nodes.length, 2);
        expect(canvas.connections.single.id, 'old');
        expect(canvas.toolResults.single['isError'], true);
        expect(
          jsonEncode(server.requests.last['messages']),
          contains(deny ? 'Blocked:' : 'no changes applied'),
        );
        await _unmount(tester);
      }
    },
  );
  testWidgets(
    'ask_user pauses then passes the actual selected answer to the model',
    (tester) async {
      server.reply = (round) => round == 1
          ? {
              'calls': [
                _call('ask_user', ['Choose quality', 'Light,Strong']),
              ],
            }
          : {'text': 'Answer received.'};
      await _pump(tester, state, canvas);
      await _send(tester, 'Ask before choosing');
      await _until(
        tester,
        () => find.text('Choose quality').evaluate().isNotEmpty,
      );
      expect(server.requests.length, 1);
      expect(canvas.toolResults, isEmpty);
      await tester.tap(find.widgetWithText(ActionChip, 'Strong'));
      await _until(
        tester,
        () => canvas.api!.exportMessages().any(
          (m) => m['content'] == 'Answer received.',
        ),
      );
      expect(server.requests.length, 2);
      expect(jsonEncode(server.requests.last['messages']), contains('Strong'));
      expect(
        canvas.toolResults.single['content'],
        contains('"answer":"Strong"'),
      );
      await _unmount(tester);
    },
  );
  testWidgets(
    'stopping an unanswered question permits immediate new chat without leakage',
    (tester) async {
      server.reply = (round) => round == 1
          ? {
              'calls': [
                _call('ask_user', ['Old question', 'Yes,No']),
              ],
            }
          : {'text': 'New answer.'};
      await _pump(tester, state, canvas);
      await _send(tester, 'Old task');
      await _until(
        tester,
        () => find.text('Old question').evaluate().isNotEmpty,
      );
      final stop = find
          .descendant(
            of: find.byTooltip('Stop generating'),
            matching: find.byWidgetPredicate((w) => w is FilledButton),
          )
          .first;
      tester.widget<FilledButton>(stop).onPressed!();
      canvas.api!.importMessages([]);
      await tester.pump();
      await _send(tester, 'New task');
      await _until(
        tester,
        () => canvas.api!.exportMessages().any(
          (m) => m['content'] == 'New answer.',
        ),
      );
      expect(
        canvas.api!.exportMessages().any(
          (m) => (m['content'] as String).contains('Old question'),
        ),
        false,
      );
      expect(
        jsonEncode(server.requests.last['messages']),
        isNot(contains('Old question')),
      );
      expect(canvas.toolResults, isEmpty);
      await _unmount(tester);
    },
  );
  testWidgets(
    'stop followed by synchronous send cannot answer the cancelled question',
    (tester) async {
      server.reply = (round) => round == 1
          ? {
              'calls': [
                _call('ask_user', ['Old question', 'Yes,No']),
              ],
            }
          : {'text': 'New answer.'};
      await _pump(tester, state, canvas);
      await _send(tester, 'Old task');
      await _until(
        tester,
        () => find.text('Old question').evaluate().isNotEmpty,
      );
      final input = tester.widget<TextField>(
        find.byKey(const ValueKey('ai-chat-input')),
      );
      final stop = find
          .descendant(
            of: find.byTooltip('Stop generating'),
            matching: find.byWidgetPredicate((w) => w is FilledButton),
          )
          .first;
      // Deliberately do not pump between stop and submit: cleanup of the
      // cancelled question has not resumed from its await yet.
      tester.widget<FilledButton>(stop).onPressed!();
      input.controller!.text = 'New task';
      input.onSubmitted!('New task');
      expect(
        canvas.api!.exportMessages().any(
          (m) => m['role'] == 'user' && m['content'] == 'New task',
        ),
        true,
      );
      await _until(
        tester,
        () => canvas.api!.exportMessages().any(
          (m) => m['content'] == 'New answer.',
        ),
      );
      expect(server.requests.length, 2);
      expect(canvas.toolResults, isEmpty);
      await _unmount(tester);
    },
  );
  testWidgets(
    'missing streamed tool payload cannot regenerate and execute another edit',
    (tester) async {
      server.reply = (round) => switch (round) {
        1 => {'finish': 'tool_calls'},
        2 => {
          'calls': [
            _call('add_node', ['clip']),
          ],
        },
        _ => {'text': 'Unexpected regenerated edit.'},
      };
      await _pump(tester, state, canvas);
      await _send(tester, 'Add exactly the requested node');
      await _until(
        tester,
        () => canvas.api!.exportMessages().any(
          (m) =>
              (m['content'] as String).contains('Incomplete tool call') ||
              m['content'] == 'Unexpected regenerated edit.',
        ),
      );
      expect(server.requests.length, 1);
      expect(canvas.nodes.length, 2);
      expect(canvas.toolResults, isEmpty);
      await _unmount(tester);
    },
  );
  testWidgets(
    'incomplete streamed tools do not regenerate or mutate the graph',
    (tester) async {
      server.reply = (_) => {'incomplete': true};
      await _pump(tester, state, canvas);
      await _send(tester, 'Make a node');
      await _until(
        tester,
        () => canvas.api!.exportMessages().any(
          (m) => (m['content'] as String).contains('Incomplete tool call'),
        ),
      );
      expect(server.requests.length, 1);
      expect(canvas.nodes.length, 2);
      expect(canvas.applications, 0);
      await _unmount(tester);
    },
  );
  testWidgets(
    'text continuation preserves the original goal and completed tools',
    (tester) async {
      server.reply = (round) => switch (round) {
        1 => {
          'calls': [
            _call('add_node', ['clip']),
          ],
        },
        2 => {'text': 'Partial analysis,', 'finish': 'length'},
        _ => {'text': 'continued.'},
      };
      await _pump(tester, state, canvas);
      await _send(tester, 'Original request: add exactly one clip');
      await _until(
        tester,
        () => canvas.api!.exportMessages().any(
          (m) => (m['content'] as String).contains('continued.'),
        ),
      );
      expect(server.requests.length, 3);
      final continuation = jsonEncode(server.requests.last['messages']);
      expect(continuation, contains('Original request: add exactly one clip'));
      expect(continuation, contains('actual-0'));
      expect(continuation, contains('tool_call_id'));
      expect(canvas.nodes.length, 3);
      expect(canvas.toolResults.length, 1);
      await _unmount(tester);
    },
  );

  testWidgets('repeated tool responses stop at the request-wide round limit', (
    tester,
  ) async {
    server.reply = (_) => {
      'calls': [_call('list_nodes')],
    };
    await _pump(tester, state, canvas);
    await _send(tester, 'Inspect repeatedly');
    await _until(
      tester,
      () => canvas.api!.exportMessages().any(
        (m) =>
            (m['content'] as String).contains('Tool execution limit reached'),
      ),
      // Twenty-five real HTTP/UI rounds can exceed the single-round deadline
      // when the complete suite shares CPU with native integration builds.
      // Keep the 25-request/result assertions below; bound only the harness wait.
      timeout: const Duration(seconds: 45),
      diagnostics: () => jsonEncode({
        'requests': server.requests.length,
        'toolResults': canvas.toolResults.length,
        'recentMessages': canvas.api!.exportMessages().reversed.take(3).map(
          (message) => {
            'role': message['role'],
            'content': (message['content'] as String).substring(0,
              ((message['content'] as String).length).clamp(0, 250)),
          },
        ).toList(),
      }),
    );
    expect(server.requests.length, 25);
    expect(canvas.applications, 0);
    expect(canvas.toolResults.where((b) => b['isError'] == true).length, 1);
    await _unmount(tester);
  });
}
