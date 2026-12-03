import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffmpegpp_gui/services/pipeline_autosave.dart';
import 'package:flutter_test/flutter_test.dart';

final class _DraftIo extends IOOverrides {
  bool failRenames = false;
  String? failReadPath;
  String? failDeletePath;

  @override
  File createFile(String path) => _DraftFile(super.createFile(path), this);
}

class _DraftFile implements File {
  _DraftFile(this.file, this.control);
  final File file;
  final _DraftIo control;

  @override
  String get path => file.path;
  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) =>
      file.create(recursive: recursive, exclusive: exclusive);
  @override
  Future<bool> exists() => file.exists();
  @override
  Future<String> readAsString({Encoding encoding = utf8}) {
    if (path == control.failReadPath) {
      throw FileSystemException(
        'Denied read',
        path,
        const OSError('denied', 13),
      );
    }
    return file.readAsString(encoding: encoding);
  }

  @override
  Future<Uint8List> readAsBytes() {
    if (path == control.failReadPath) {
      throw FileSystemException(
        'Denied read',
        path,
        const OSError('denied', 13),
      );
    }
    return file.readAsBytes();
  }

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) => file.writeAsString(
    contents,
    mode: mode,
    encoding: encoding,
    flush: flush,
  );

  @override
  Future<File> rename(String newPath) {
    if (control.failRenames)
      throw const FileSystemException('Replacement failed');
    return file.rename(newPath);
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) {
    if (path == control.failDeletePath) {
      throw const FileSystemException('Deletion failed');
    }
    return file.delete(recursive: recursive);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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

  test('truncated or failed writes preserve the old draft and do not poison the queue', () async {
    const key = 'retry';
    await PipelineAutosave.save(key, graph('old'));
    PipelineAutosave.writeOverride = (file, contents) async {
      await file.writeAsString(contents.substring(0, 8), flush: true);
    };
    await expectLater(
      PipelineAutosave.save(key, graph('truncated')),
      throwsA(isA<FileSystemException>()),
    );
    expect(await PipelineAutosave.load(key), graph('old'));
    PipelineAutosave.writeOverride = (file, contents) async {
      throw const FileSystemException('injected write failure');
    };
    await expectLater(
      PipelineAutosave.save(key, graph('failed')),
      throwsA(isA<FileSystemException>()),
    );
    expect(await PipelineAutosave.load(key), graph('old'));
    PipelineAutosave.writeOverride = null;
    await PipelineAutosave.save(key, graph('retry'));
    expect(await PipelineAutosave.load(key), graph('retry'));
    expect(await directory.list().length, 1);
    await PipelineAutosave.clear(key);
    expect(await PipelineAutosave.load(key), isNull);
  });

  test(
    'encoding failures throw asynchronously and preserve the previous draft',
    () async {
      const key = 'encoding-failure';
      await PipelineAutosave.save(key, graph('old'));
      final before = await hashedFile(key).readAsString();
      await expectLater(
        PipelineAutosave.save(key, {'unsupported': Object()}),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );
      expect(await hashedFile(key).readAsString(), before);
      expect(await PipelineAutosave.load(key), graph('old'));
      await PipelineAutosave.save(key, graph('retry'));
      expect(await PipelineAutosave.load(key), graph('retry'));
    },
  );

  test('atomic replacement failure throws, cleans staging, and preserves reopening', () async {
    const key = 'rename-failure';
    await PipelineAutosave.save(key, graph('old'));
    final before = await hashedFile(key).readAsString();
    final io = _DraftIo()..failRenames = true;
    await IOOverrides.runWithIOOverrides(() async {
      await expectLater(
        PipelineAutosave.save(key, graph('failed')),
        throwsA(isA<FileSystemException>()),
      );
    }, io);
    expect(await hashedFile(key).readAsString(), before);
    expect(await PipelineAutosave.load(key), graph('old'));
    expect(await directory.list().length, 1);
    await PipelineAutosave.save(key, graph('retry'));
    expect(await PipelineAutosave.load(key), graph('retry'));
  });

  test(
    'a failed pending save does not poison an already queued successor',
    () async {
      const key = 'queued-failure';
      await PipelineAutosave.save(key, graph('old'));
      final entered = Completer<void>();
      final release = Completer<void>();
      var writes = 0;
      PipelineAutosave.writeOverride = (file, contents) async {
        if (++writes == 1) {
          entered.complete();
          await release.future;
          throw const FileSystemException('First write failed');
        }
        await file.writeAsString(contents, flush: true);
      };
      final failed = expectLater(
        PipelineAutosave.save(key, graph('failed')),
        throwsA(isA<FileSystemException>()),
      );
      await entered.future;
      final retry = PipelineAutosave.save(key, graph('retry'));
      release.complete();
      await Future.wait([failed, retry]);
      expect(await PipelineAutosave.load(key), graph('retry'));
      await PipelineAutosave.clear(key);
      expect(await PipelineAutosave.load(key), isNull);
    },
  );

  test(
    'load reports corrupt envelopes and denied reads without changing files',
    () async {
      const key = 'read-failure';
      final file = hashedFile(key);
      const malformed = '{incomplete';
      await file.writeAsString(malformed);
      await expectLater(
        PipelineAutosave.load(key),
        throwsA(isA<FormatException>()),
      );
      expect(await file.readAsString(), malformed);
      await file.writeAsString(jsonEncode({'key': key, 'graph': false}));
      await expectLater(
        PipelineAutosave.load(key),
        throwsA(isA<FormatException>()),
      );
      await PipelineAutosave.save(key, graph('old'));
      final before = await file.readAsString();
      final io = _DraftIo()..failReadPath = file.path;
      await IOOverrides.runWithIOOverrides(() async {
        await expectLater(
          PipelineAutosave.load(key),
          throwsA(isA<FileSystemException>()),
        );
      }, io);
      expect(await file.readAsString(), before);
      expect(await PipelineAutosave.load(key), graph('old'));
    },
  );

  test(
    'a valid legacy draft can recover from a damaged current envelope',
    () async {
      const key = 'legacy-fallback';
      const malformed = '{incomplete';
      await hashedFile(key).writeAsString(malformed);
      await legacyFile(key)
          .writeAsString(jsonEncode({'key': key, 'graph': graph('legacy')}));
      expect(await PipelineAutosave.load(key), graph('legacy'));
      expect(await hashedFile(key).readAsString(), malformed);
    },
  );

  final corruptLegacyCases = <String, List<int>>{
    'bad JSON': utf8.encode('{incomplete'),
    'non-object JSON': utf8.encode('[]'),
    'invalid UTF-8': [0xff, 0xfe, 0x7b],
  };
  for (final entry in corruptLegacyCases.entries) {
    test(
      'clear preserves legacy ${entry.key} without blocking valid hashed draft cleanup',
      () async {
        const key = 'corrupt-legacy';
        await PipelineAutosave.save(key, graph('valid-current'));
        final legacy = legacyFile(key);
        await legacy.writeAsBytes(entry.value, flush: true);
        expect(await PipelineAutosave.load(key), graph('valid-current'));

        await PipelineAutosave.clear(key);
        expect(await hashedFile(key).exists(), isFalse);
        expect(await legacy.readAsBytes(), entry.value);
        await expectLater(
          PipelineAutosave.load(key),
          throwsA(isA<FormatException>()),
        );

        // A later save/clear remains usable, and never discards the unknown owner.
        await PipelineAutosave.save(key, graph('next'));
        expect(await PipelineAutosave.load(key), graph('next'));
        await PipelineAutosave.clear(key);
        expect(await hashedFile(key).exists(), isFalse);
        expect(await legacy.readAsBytes(), entry.value);
      },
    );
  }

  for (final failure in ['read', 'delete']) {
    test(
      'legacy $failure I/O failures still escape clear and permit retry',
      () async {
        const key = 'legacy-io-failure';
        await PipelineAutosave.save(key, graph('valid-current'));
        final legacy = legacyFile(key);
        final contents = jsonEncode({'key': key, 'graph': graph('legacy')});
        await legacy.writeAsString(contents, flush: true);
        final io = _DraftIo();
        if (failure == 'read') {
          io.failReadPath = legacy.path;
        } else {
          io.failDeletePath = legacy.path;
        }
        await IOOverrides.runWithIOOverrides(() async {
          await expectLater(
            PipelineAutosave.clear(key),
            throwsA(isA<FileSystemException>()),
          );
        }, io);
        expect(await legacy.readAsString(), contents);
        await PipelineAutosave.clear(key);
        expect(await legacy.exists(), isFalse);
        expect(await PipelineAutosave.load(key), isNull);
      },
    );
  }

  test(
    'failed clear throws and a retry remains available in the same queue',
    () async {
      const key = 'clear-failure';
      await PipelineAutosave.save(key, graph('retained'));
      final io = _DraftIo()..failDeletePath = hashedFile(key).path;
      await IOOverrides.runWithIOOverrides(() async {
        await expectLater(
          PipelineAutosave.clear(key),
          throwsA(isA<FileSystemException>()),
        );
      }, io);
      expect(await PipelineAutosave.load(key), graph('retained'));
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
