import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffmpegpp_gui/services/pipeline_autosave.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  Directory? previousDirectory;
  Future<void> Function(File file, String contents)? previousWriter;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('pipeline_autosave_');
    previousDirectory = PipelineAutosave.directoryOverride;
    previousWriter = PipelineAutosave.writeOverride;
    PipelineAutosave.directoryOverride = directory;
    PipelineAutosave.writeOverride = null;
  });
  tearDown(() async {
    PipelineAutosave.directoryOverride = previousDirectory;
    PipelineAutosave.writeOverride = previousWriter;
    await directory.delete(recursive: true);
  });

  File hashedFile(String key) => File(
    '${directory.path}${Platform.pathSeparator}'
    'draft_${sha256.convert(utf8.encode(key))}.json',
  );
  File legacyFile(String key) => File(
    '${directory.path}${Platform.pathSeparator}'
    'draft_${key.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.json',
  );
  Map<String, dynamic> graph(String id) => {
    'nodes': [
      {'id': id},
    ],
    'connections': <dynamic>[],
  };
  String source(String path, String id) =>
      PipelineAutosave.keyForVideo(path, fallbackId: id);

  test(
    'reimported file UUIDs share a normalized absolute source identity',
    () async {
      final path = '${directory.path}${Platform.pathSeparator}clip.mp4';
      final alias =
          '${directory.path}${Platform.pathSeparator}'
          'nested${Platform.pathSeparator}..${Platform.pathSeparator}clip.mp4';
      final oldKey = source(path, 'old-import-uuid');
      final newKey = source(alias, 'new-import-uuid');
      expect(newKey, oldKey);
      expect(
        source('clip.mp4', 'relative'),
        source(File('clip.mp4').absolute.path, 'absolute'),
      );
      await PipelineAutosave.save(oldKey, graph('restored'));
      expect(await PipelineAutosave.load(newKey), graph('restored'));
      expect(source('', 'first'), isNot(source('', 'second')));
      expect(source('', path), isNot(oldKey));
    },
  );

  test(
    'container identity follows ordered sources across regenerated UUIDs',
    () async {
      final first = '${directory.path}${Platform.pathSeparator}first.mp4';
      final second = '${directory.path}${Platform.pathSeparator}second.mp4';
      final oldKey = PipelineAutosave.keyForContainer('Collection', [
        source(first, 'old-first'),
        source(second, 'old-second'),
      ]);
      final newKey = PipelineAutosave.keyForContainer('Collection', [
        source(first, 'new-first'),
        source(second, 'new-second'),
      ]);
      expect(newKey, oldKey);
      expect(
        PipelineAutosave.keyForContainer('Collection', [
          source(second, 'new-second'),
          source(first, 'new-first'),
        ]),
        isNot(oldKey),
      );
      expect(
        PipelineAutosave.keyForContainer('Collection', ['a,b', 'c']),
        isNot(PipelineAutosave.keyForContainer('Collection', ['a', 'b,c'])),
      );
      await PipelineAutosave.save(oldKey, graph('container'));
      expect(await PipelineAutosave.load(newKey), graph('container'));
    },
  );

  test(
    'hashed filenames isolate colliding legacy names and bound long keys',
    () async {
      const first = 'container:clip.a:shared';
      const second = 'container:clip/a:shared';
      final longKey = 'container:${List.filled(2000, '项目/').join()}';
      expect(legacyFile(first).path, legacyFile(second).path);
      await PipelineAutosave.save(first, graph('first'));
      await PipelineAutosave.save(second, graph('second'));
      await PipelineAutosave.save(longKey, graph('long'));
      expect(await PipelineAutosave.load(first), graph('first'));
      expect(await PipelineAutosave.load(second), graph('second'));
      expect(await PipelineAutosave.load(longKey), graph('long'));
      final files = await directory.list().toList();
      expect(files, hasLength(3));
      for (final file in files) {
        expect(file, isA<File>());
        expect(
          file.uri.pathSegments.last,
          matches(RegExp(r'^draft_[a-f0-9]{64}[.]json$')),
        );
      }
      await PipelineAutosave.clear(first);
      expect(await PipelineAutosave.load(first), isNull);
      expect(await PipelineAutosave.load(second), graph('second'));
      await PipelineAutosave.clear(longKey);
      expect(await PipelineAutosave.load(longKey), isNull);
    },
  );

  test(
    'hashed and legacy envelopes must contain the requested original key',
    () async {
      const key = 'video:matching';
      await hashedFile(key).writeAsString(
        jsonEncode({'key': 'another-key', 'graph': graph('wrong-hash')}),
      );
      expect(await PipelineAutosave.load(key), isNull);
      final legacy = legacyFile(key);
      await legacy.writeAsString(
        jsonEncode({'key': 'video/matching', 'graph': graph('wrong-legacy')}),
      );
      expect(await PipelineAutosave.load(key), isNull);
      await PipelineAutosave.clear(key);
      expect(
        await legacy.exists(),
        isTrue,
        reason: 'A colliding legacy owner must survive',
      );
      await legacy.writeAsString(
        jsonEncode({'key': key, 'graph': graph('legacy')}),
      );
      expect(await PipelineAutosave.load(key), graph('legacy'));
      await PipelineAutosave.save(key, graph('new'));
      expect(await PipelineAutosave.load(key), graph('new'));
      await PipelineAutosave.clear(key);
      expect(await hashedFile(key).exists(), isFalse);
      expect(await legacy.exists(), isFalse);
      expect(await PipelineAutosave.load(key), isNull);
    },
  );

  test(
    'clear waits for an earlier save and a following load observes removal',
    () async {
      const key = 'save-clear-load';
      final entered = Completer<void>();
      final release = Completer<void>();
      PipelineAutosave.writeOverride = (file, contents) async {
        entered.complete();
        await release.future;
        await file.writeAsString(contents, flush: true);
      };
      final saving = PipelineAutosave.save(key, graph('pending'));
      Future<void>? clearing;
      Future<Map<String, dynamic>?>? loading;
      try {
        await entered.future.timeout(const Duration(seconds: 5));
        clearing = PipelineAutosave.clear(key);
        loading = PipelineAutosave.load(key);
      } finally {
        release.complete();
        await saving;
        await clearing;
      }
      expect(await loading, isNull);
      expect(await hashedFile(key).exists(), isFalse);
    },
  );

  test(
    'save freezes nested graph values before the first asynchronous step',
    () async {
      const key = 'snapshot';
      final original = graph('original');
      final saving = PipelineAutosave.save(key, original);
      (original['nodes'] as List).single['id'] = 'edited-later';
      (original['nodes'] as List).add({'id': 'added-later'});
      await saving;
      expect(await PipelineAutosave.load(key), graph('original'));
    },
  );

  test(
    'atomic replacement keeps the previous draft visible until commit',
    () async {
      const key = 'atomic';
      await PipelineAutosave.save(key, graph('old'));
      final oldContents = await hashedFile(key).readAsString();
      final entered = Completer<File>();
      final release = Completer<void>();
      PipelineAutosave.writeOverride = (file, contents) async {
        await file.writeAsString(contents.substring(0, 8), flush: true);
        entered.complete(file);
        await release.future;
        await file.writeAsString(contents, flush: true);
      };
      final saving = PipelineAutosave.save(key, graph('new'));
      try {
        final temporary = await entered.future.timeout(
          const Duration(seconds: 5),
        );
        expect(temporary.parent.path, directory.path);
        expect(temporary.path, isNot(hashedFile(key).path));
        expect(await hashedFile(key).readAsString(), oldContents);
      } finally {
        release.complete();
        await saving;
      }
      expect(await PipelineAutosave.load(key), graph('new'));
      expect(
        await directory.list().length,
        1,
        reason: 'Temporary files must be removed',
      );
    },
  );

  test(
    'truncated or failed writes preserve the old draft and do not poison the queue',
    () async {
      const key = 'retry';
      await PipelineAutosave.save(key, graph('old'));
      PipelineAutosave.writeOverride = (file, contents) async {
        await file.writeAsString(contents.substring(0, 8), flush: true);
      };
      await PipelineAutosave.save(key, graph('truncated'));
      expect(await PipelineAutosave.load(key), graph('old'));
      PipelineAutosave.writeOverride = (file, contents) async {
        throw const FileSystemException('injected write failure');
      };
      await PipelineAutosave.save(key, graph('failed'));
      expect(await PipelineAutosave.load(key), graph('old'));
      PipelineAutosave.writeOverride = null;
      await PipelineAutosave.save(key, graph('retry'));
      expect(await PipelineAutosave.load(key), graph('retry'));
      expect(await directory.list().length, 1);
      await PipelineAutosave.clear(key);
      expect(await PipelineAutosave.load(key), isNull);
    },
  );

  test('a pending write only blocks operations for its own key', () async {
    const first = 'independent-first';
    const second = 'independent-second';
    final entered = Completer<void>();
    final release = Completer<void>();
    PipelineAutosave.writeOverride = (file, contents) async {
      if ((jsonDecode(contents) as Map)['key'] == first) {
        entered.complete();
        await release.future;
      }
      await file.writeAsString(contents, flush: true);
    };
    final pending = PipelineAutosave.save(first, graph('first'));
    try {
      await entered.future.timeout(const Duration(seconds: 5));
      await PipelineAutosave.save(
        second,
        graph('second'),
      ).timeout(const Duration(seconds: 5));
      expect(await PipelineAutosave.load(second), graph('second'));
    } finally {
      release.complete();
      await pending;
    }
    expect(await PipelineAutosave.load(first), graph('first'));
  });
}
