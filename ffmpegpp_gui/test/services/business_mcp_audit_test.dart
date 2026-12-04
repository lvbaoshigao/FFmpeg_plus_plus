import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

const _deadline = Duration(seconds: 5);

Map<String, dynamic> _toolCall(String name, [Object? arguments = const {}]) => {
  'jsonrpc': '2.0',
  'id': 42,
  'method': 'tools/call',
  'params': {'name': name, 'arguments': arguments},
};

String _toolText(dynamic body) =>
    ((body['result']['content'] as List).single as Map)['text'] as String;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late AppState state;
  late int port;

  Future<(int, dynamic)> post(String text, {String? token}) async {
    final client = HttpClient()..connectionTimeout = _deadline;
    try {
      final request = await client.post('127.0.0.1', port, '/');
      request.headers.contentType = ContentType.json;
      if (token != null) request.headers.set('x-mcp-token', token);
      request.write(text);
      final response = await request.close().timeout(_deadline);
      final body = await utf8.decoder.bind(response).join().timeout(_deadline);
      return (response.statusCode, body.isEmpty ? null : jsonDecode(body));
    } finally {
      client.close(force: true);
    }
  }

  Future<(int, dynamic)> rpc(Object? payload, {String? token}) =>
      post(jsonEncode(payload), token: token);

  setUp(() async {
    state = AppState();
    state.config.mcpHost = '127.0.0.1';
    state.config.mcpPort = 0;
    state.config.mcpAllowWrite = true;
    state.config.mcpAllowFsAccess = true;
    state.mcpBindForTest = (address, requestedPort) async {
      final server = await HttpServer.bind(address, requestedPort);
      port = server.port;
      return server;
    };
    expect(await state.startMcpServer().timeout(_deadline), isTrue);
  });

  tearDown(() async {
    await state.stopMcpServer().timeout(_deadline);
    state.dispose();
  });

  test('batch limit accepts 128 and rejects 129 before any write', () async {
    var writes = 0;
    state.mcpOnClearAll = () => writes++;
    final accepted = List.generate(
      128,
      (id) => {'jsonrpc': '2.0', 'id': id, 'method': 'ping'},
    );
    final (ok, replies) = await rpc(accepted);
    expect(ok, HttpStatus.ok);
    expect(replies, hasLength(128));
    expect(
      (replies as List).map((reply) => reply['id']),
      orderedEquals(List.generate(128, (id) => id)),
    );

    final rejected = <Object?>[
      _toolCall('clear_all'),
      ...List<Object?>.filled(128, null),
    ];
    final (status, error) = await rpc(rejected);
    expect(status, HttpStatus.badRequest);
    expect(error, isA<Map<String, dynamic>>());
    expect(error['id'], isNull);
    expect(error['error']['code'], -32600);
    expect(writes, 0, reason: 'an oversized batch is rejected as a whole');
  });

  test('a large null batch produces one bounded error response', () async {
    // This is below the 4 MiB body cap and previously expanded into 200000
    // separately allocated error maps and a much larger response body.
    final (status, body) = await rpc(List<Object?>.filled(200000, null));
    expect(status, HttpStatus.badRequest);
    expect(body, isA<Map<String, dynamic>>());
    expect(body['error']['code'], -32600);
    expect(jsonEncode(body).length, lessThan(512));
  });

  test('empty batches and valid JSON scalars are invalid requests', () async {
    for (final payload in <Object?>[[], null, true, 17, 'ping']) {
      final (status, body) = await rpc(payload);
      expect(status, HttpStatus.badRequest);
      expect(body['error']['code'], -32600);
      expect(body['id'], isNull);
    }
    final (status, body) = await post('{');
    expect(status, HttpStatus.badRequest);
    expect(body['error']['code'], -32700);
  });

  test('invalid envelopes never execute enabled write tools', () async {
    var writes = 0;
    state.mcpOnClearAll = () => writes++;
    final valid = _toolCall('clear_all');
    final invalid = <Map<String, dynamic>>[
      {},
      {...valid}..remove('jsonrpc'),
      {...valid, 'jsonrpc': '1.0'},
      {...valid, 'jsonrpc': 2},
      {...valid}..remove('method'),
      for (final method in <Object?>[null, '', 7, false, [], {}])
        {...valid, 'method': method},
      for (final id in <Object>[true, [], {}]) {...valid, 'id': id},
    ];
    for (final payload in invalid) {
      final (status, body) = await rpc(payload);
      expect(status, HttpStatus.ok);
      expect(body['error']['code'], -32600, reason: jsonEncode(payload));
      expect(body['id'], isNull);
    }
    expect(writes, 0);
  });

  test(
    'invalid params and tool arguments are rejected before callbacks',
    () async {
      var writes = 0;
      state.mcpOnClearAll = () => writes++;
      state.mcpOnModifyNode = (_, _) {
        writes++;
        return true;
      };
      state.mcpOnAddNode = (_, _, _) {
        writes++;
        return 'new-node';
      };
      state.mcpOnDeleteNode = (_) => writes++;
      final valid = _toolCall('clear_all');
      final invalid = <Map<String, dynamic>>[
        {...valid}..remove('params'),
        for (final params in <Object?>[null, [], true, 7, 'bad'])
          {...valid, 'params': params},
        {...valid, 'params': {}},
        {
          ...valid,
          'params': {'name': 7},
        },
        {
          ...valid,
          'params': {'name': ''},
        },
        for (final args in <Object?>[null, [], false, 7, 'bad'])
          _toolCall('clear_all', args),
        _toolCall('clear_all', {'unexpected': true}),
        _toolCall('delete_node'),
        _toolCall('add_node', {'type': 'audioVolume', 'x': 'bad'}),
        _toolCall('add_node', {'type': 7}),
        _toolCall('modify_node_params', {'nodeId': 'node'}),
        _toolCall('modify_node_params', {'nodeId': 'node', 'params': []}),
        _toolCall('modify_node_params', {'nodeId': 7, 'params': {}}),
        {
          'jsonrpc': '2.0',
          'id': 42,
          'method': 'resources/read',
          'params': {'uri': []},
        },
        {
          'jsonrpc': '2.0',
          'id': 42,
          'method': 'initialize',
          'params': {'protocolVersion': 7},
        },
      ];
      for (final payload in invalid) {
        final (status, body) = await rpc(payload);
        expect(status, HttpStatus.ok);
        expect(body['error']['code'], -32602, reason: jsonEncode(payload));
        expect(body['id'], 42);
      }
      expect(writes, 0);
    },
  );

  test('valid named arguments still reach the intended callbacks', () async {
    var clears = 0;
    Map<String, dynamic>? modified;
    state.mcpOnClearAll = () => clears++;
    state.mcpOnModifyNode = (nodeId, params) {
      expect(nodeId, 'node');
      modified = params;
      return true;
    };
    state.mcpOnAddNode = (type, x, y) {
      expect(type, 'plugin:sample/custom');
      expect(x, 2.5);
      expect(y, 200);
      return 'new-node';
    };
    final (clearStatus, clearBody) = await rpc({
      'jsonrpc': '2.0',
      'id': 'clear',
      'method': 'tools/call',
      'params': {'name': 'clear_all'},
    });
    expect(clearStatus, HttpStatus.ok);
    expect(clearBody['error'], isNull);
    expect(clears, 1);
    final (_, modifyBody) = await rpc(
      _toolCall('modify_node_params', {
        'nodeId': 'node',
        'params': {
          'arbitrary_node_setting': ['kept', 7],
        },
      }),
    );
    expect(modifyBody['error'], isNull);
    expect(modified, {
      'arbitrary_node_setting': ['kept', 7],
    });
    final (_, addBody) = await rpc(
      _toolCall('add_node', {'type': 'plugin:sample/custom', 'x': 2.5}),
    );
    expect(addBody['error'], isNull);
    expect(_toolText(addBody), contains('new-node'));
  });

  test('unknown tools preserve the existing MCP tool error', () async {
    final (status, body) = await rpc(
      _toolCall('no_such_tool', {'extra': true}),
    );
    expect(status, HttpStatus.ok);
    expect(body['error'], isNull);
    expect(body['result']['isError'], isTrue);
    expect(_toolText(body), 'Unknown tool: no_such_tool');
  });

  test(
    'batch item errors do not swallow notifications or later requests',
    () async {
      final (status, body) = await rpc([
        {},
        {'jsonrpc': '2.0', 'id': [], 'method': 'ping'},
        {..._toolCall('clear_all'), 'params': false},
        {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
        null,
        {'jsonrpc': '2.0', 'id': 'last', 'method': 'ping'},
      ]);
      expect(status, HttpStatus.ok);
      expect(body, hasLength(5));
      expect((body as List).take(4).map((reply) => reply['error']['code']), [
        -32600,
        -32600,
        -32602,
        -32600,
      ]);
      expect(body.last, {'jsonrpc': '2.0', 'id': 'last', 'result': {}});
    },
  );

  test(
    'valid notifications stay empty while explicit null ids get replies',
    () async {
      final notification = {
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
        'params': {},
      };
      for (final payload in <Object>[
        notification,
        [notification, notification],
      ]) {
        final (status, body) = await rpc(payload);
        expect(status, HttpStatus.accepted);
        expect(body, isNull);
      }
      for (final id in <Object?>[null, 0, 2.5, 'request']) {
        final (status, body) = await rpc({
          'jsonrpc': '2.0',
          'id': id,
          'method': 'ping',
        });
        expect(status, HttpStatus.ok);
        expect(body, {'jsonrpc': '2.0', 'id': id, 'result': {}});
      }
    },
  );

  test('LAN authentication stays enabled without logging its token', () async {
    await state.stopMcpServer();
    state.config.mcpHost = '0.0.0.0';
    expect(await state.startMcpServer().timeout(_deadline), isTrue);
    final token = state.mcpToken;
    expect(token, isNotNull);
    expect(token, hasLength(32));
    expect(
      state.logEntries.any((entry) => entry.message.contains(token!)),
      isFalse,
    );
    expect(
      state.logEntries.where((entry) => entry.category == 'warn').last.message,
      contains('认证'),
    );
    final (denied, _) = await rpc(_toolCall('read_logs'));
    expect(denied, HttpStatus.unauthorized);
    final (status, body) = await rpc(_toolCall('read_logs'), token: token);
    expect(status, HttpStatus.ok);
    expect(body['result']['isError'], isNull);
    expect(_toolText(body), isNot(contains(token!)));
  });

  test('task detail paths follow the file system access switch', () async {
    final task = TaskInfo(
      id: 'audit-task',
      videoId: 'video',
      filename: 'clip.mp4',
      inputPath: '/private/mcp-audit/input/clip.mp4',
      outputPath: '/private/mcp-audit/output/clip.mp4',
      config: TranscodeConfig(),
    );
    state.addTaskForTest(task);
    for (final allowFs in [false, true, false]) {
      state.config.mcpAllowFsAccess = allowFs;
      final (status, body) = await rpc(
        _toolCall('get_task_info', {'taskId': task.id}),
      );
      expect(status, HttpStatus.ok);
      expect(body['result']['isError'], isNull);
      final info = jsonDecode(_toolText(body)) as Map<String, dynamic>;
      expect(info['id'], task.id);
      expect(info['filename'], task.filename);
      expect(info['status'], TaskStatus.pending.name);
      expect(info.containsKey('inputPath'), allowFs);
      expect(info.containsKey('outputPath'), allowFs);
      if (allowFs) {
        expect(info['inputPath'], task.inputPath);
        expect(info['outputPath'], task.outputPath);
      } else {
        expect(jsonEncode(body), isNot(contains('/private/mcp-audit')));
      }
      final (_, resource) = await rpc({
        'jsonrpc': '2.0',
        'id': 'tasks',
        'method': 'resources/read',
        'params': {'uri': 'tasks://all'},
      });
      if (allowFs) {
        expect(resource['error'], isNull);
      } else {
        expect(resource['error']['code'], -32000);
      }
    }
  });
}
