import 'dart:io';

import 'package:ffmpegpp_gui/services/ai_chat_history.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<String?> save({
    String? path,
    String title = 'Saved',
    List<Map<String, dynamic>> messages = const [],
  }) => AiChatHistory.saveSession(
    title: title,
    provider: 'openai',
    model: 'model-a',
    messages: messages,
    filePath: path,
  );

  test(
    'saving captures nested messages before the first asynchronous lookup',
    () async {
      final directory = AiChatHistory.directoryOverride!;
      final messages = <Map<String, dynamic>>[
        {
          'role': 'user',
          'blocks': [
            {'text': 'original'},
          ],
        },
      ];
      final pending = save(
        path: '${directory.path}/snapshot.json',
        messages: messages,
      );
      ((messages.single['blocks'] as List).single as Map)['text'] = 'edited';
      messages.clear();
      final path = await pending;
      expect(path, isNotNull);
      expect((await AiChatHistory.loadSession(path!))?['messages'], [
        {
          'role': 'user',
          'blocks': [
            {'text': 'original'},
          ],
        },
      ]);
    },
  );

  test(
    'concurrent updates all succeed and preserve the latest invocation',
    () async {
      final directory = AiChatHistory.directoryOverride!;
      final path = '${directory.path}/shared.json';
      final writes = [
        for (var i = 0; i < 16; i++) save(path: path, title: 'revision $i'),
      ];
      expect(await Future.wait(writes), everyElement(path));
      expect((await AiChatHistory.loadSession(path))?['title'], 'revision 15');
      expect((await directory.list().toList()).map((entry) => entry.path), [
        path,
      ]);
    },
  );

  test('new sessions created in one burst have independent paths', () async {
    final writes = [for (var i = 0; i < 32; i++) save(title: 'session $i')];
    final paths = await Future.wait(writes);
    expect(paths, everyElement(isNotNull));
    expect(paths.toSet(), hasLength(writes.length));
    final sessions = await AiChatHistory.listSessions();
    expect(
      sessions.map((entry) => entry['title']),
      unorderedEquals([for (var i = 0; i < 32; i++) 'session $i']),
    );
  });

  test('deleting after a pending save cannot resurrect the session', () async {
    final directory = AiChatHistory.directoryOverride!;
    final path = '${directory.path}/deleted.json';
    final pending = save(path: path);
    final deleted = AiChatHistory.deleteSession(path);
    await Future.wait([pending, deleted]);
    expect(await File(path).exists(), isFalse);
  });

  test('clearing after pending saves removes their committed files', () async {
    final directory = AiChatHistory.directoryOverride!;
    final pending = save(path: '${directory.path}/cleared.json');
    final cleared = AiChatHistory.clearAll();
    await Future.wait([pending, cleared]);
    expect(await directory.list().toList(), isEmpty);
  });

  test('deletion rejects prefix siblings and dot-dot escapes', () async {
    final directory = AiChatHistory.directoryOverride!;
    final sibling = Directory('${directory.path}_outside');
    await sibling.create();
    addTearDown(() => sibling.delete(recursive: true));
    final outside = await File(
      '${sibling.path}/keep.json',
    ).writeAsString('keep');
    await AiChatHistory.deleteSession(outside.path);
    expect(await outside.exists(), isTrue);
    final escaped =
        '${directory.path}/../${sibling.uri.pathSegments.where((s) => s.isNotEmpty).last}/keep.json';
    await AiChatHistory.deleteSession(escaped);
    expect(await outside.exists(), isTrue);
  });
}
