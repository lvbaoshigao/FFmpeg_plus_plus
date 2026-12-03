import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:flutter_test/flutter_test.dart';

final class _LibraryIo extends IOOverrides {
  bool failReads = false;
  bool failRenames = false;
  bool failBackupWrites = false;

  @override
  File createFile(String path) => _LibraryFile(super.createFile(path), this);
}

class _LibraryFile implements File {
  _LibraryFile(this.file, this.control);
  final File file;
  final _LibraryIo control;

  @override
  String get path => file.path;
  @override
  Directory get parent => file.parent;
  @override
  Future<String> readAsString({Encoding encoding = utf8}) {
    if (control.failReads && path.endsWith('config_library.json')) {
      throw FileSystemException(
        'Denied read',
        path,
        const OSError('denied', 13),
      );
    }
    return file.readAsString(encoding: encoding);
  }

  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();
  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) {
    if (control.failBackupWrites && path.contains('.library-recovery-')) {
      throw const FileSystemException('Backup unavailable');
    }
    return file.writeAsBytes(bytes, mode: mode, flush: flush);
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
    if (control.failRenames) {
      throw const FileSystemException('Atomic replacement unavailable');
    }
    return file.rename(newPath);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory root;
  late File library;
  late ConfigService service;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('config_library_safety_');
    final directory = await Directory(
      '${root.path}${Platform.pathSeparator}ffmpegpp_gui',
    ).create(recursive: true);
    library = File(
      '${directory.path}${Platform.pathSeparator}config_library.json',
    );
    service = ConfigService(supportDirectory: () async => root);
  });
  tearDown(() async {
    service.dispose();
    await root.delete(recursive: true);
  });

  List<dynamic> decode(String contents) =>
      jsonDecode(contents) as List<dynamic>;
  Future<List<dynamic>> stored() async => decode(await library.readAsString());

  test(
    'missing and loaded empty libraries are distinct successful states',
    () async {
      expect(service.libraryLoadState, LibraryLoadState.notLoaded);
      expect(await service.loadLibrary(), isEmpty);
      expect(service.libraryLoadState, LibraryLoadState.missing);
      expect(service.libraryLoadError, isNull);
      await service.saveLibrary([]);
      expect(service.libraryLoadState, LibraryLoadState.loaded);
      expect(await service.loadLibraryStrict(), isEmpty);
    },
  );

  for (final contents in ['{broken json', '{"not":"a list"}']) {
    test(
      'a whole-file parse failure blocks replacement and preserves its source: $contents',
      () async {
        await library.writeAsString(contents);
        await expectLater(
          service.loadLibrary(),
          throwsA(isA<FormatException>()),
        );
        expect(service.libraryLoadState, LibraryLoadState.failed);
        expect(service.libraryLoadError, isA<FormatException>());
        await expectLater(
          service.saveLibrary([
            {'id': 'new'},
          ]),
          throwsA(isA<StateError>()),
        );
        expect(await library.readAsString(), contents);
        await expectLater(
          service.loadLibraryStrict(),
          throwsA(isA<FormatException>()),
        );
        expect(await library.readAsString(), contents);
      },
    );
  }

  test(
    'save performs its own read preflight even without an earlier load',
    () async {
      const contents = '[incomplete';
      await library.writeAsString(contents);
      await expectLater(
        service.saveLibrary([
          {'id': 'new'},
        ]),
        throwsA(isA<FormatException>()),
      );
      expect(service.libraryLoadState, LibraryLoadState.failed);
      await expectLater(service.saveLibrary([]), throwsA(isA<StateError>()));
      expect(await library.readAsString(), contents);
    },
  );

  test(
    'denied reads are not empty libraries and explicit retry clears the guard',
    () async {
      const contents = '[{"id":"original"}]';
      await library.writeAsString(contents);
      final io = _LibraryIo()..failReads = true;
      await IOOverrides.runWithIOOverrides(() async {
        await expectLater(
          service.loadLibrary(),
          throwsA(isA<FileSystemException>()),
        );
      }, io);
      expect(service.libraryLoadState, LibraryLoadState.failed);
      await expectLater(
        service.saveLibrary([
          {'id': 'replacement'},
        ]),
        throwsA(isA<StateError>()),
      );
      expect(await library.readAsString(), contents);
      expect(await service.loadLibrary(), [
        {'id': 'original'},
      ]);
      await service.saveLibrary([
        {'id': 'replacement'},
      ]);
      expect(await stored(), [
        {'id': 'replacement'},
      ]);
      expect(service.libraryLoadError, isNull);
    },
  );

  test('unsupported primitives and malformed maps survive all unrelated edits and reloads', () async {
    final unsupported = <dynamic>[
      'unreadable record',
      null,
      {
        'id': 42,
        'opaque': {
          'keep': [1, true, null],
        },
      },
      {
        'id': 'bad-graph',
        'graph': {'nodes': 'not a list'},
      },
    ];
    await library.writeAsString(
      jsonEncode([
        {'id': 'editable', 'name': 'Before'},
        ...unsupported,
        {'id': 'deleted'},
      ]),
    );
    final visible = await service.loadLibrary();
    expect(visible, [
      {'id': 'editable', 'name': 'Before'},
      {'id': 'deleted'},
    ]);
    expect(service.libraryLoadState, LibraryLoadState.partiallyLoaded);
    expect(service.quarantinedLibraryEntryCount, unsupported.length);
    await expectLater(
      service.loadLibraryStrict(),
      throwsA(isA<FormatException>()),
    );
    expect(service.libraryLoadState, LibraryLoadState.partiallyLoaded);
    await service.saveLibrary([
      {'id': 'editable', 'name': 'After'},
    ]);
    expect(await stored(), [
      {'id': 'editable', 'name': 'After'},
      ...unsupported,
    ]);

    final reopened = ConfigService(supportDirectory: () async => root);
    addTearDown(reopened.dispose);
    expect(await reopened.loadLibrary(), [
      {'id': 'editable', 'name': 'After'},
    ]);
    await reopened.saveLibrary([]);
    expect(await stored(), unsupported);
    await reopened.saveLibrary([
      {'id': 'later'},
    ]);
    expect(
      (await stored()).where((entry) => entry is Map && entry['id'] == 'later'),
      hasLength(1),
    );
    final after = await stored();
    expect(
      after.where((entry) => entry is! Map || entry['id'] != 'later').toList(),
      unsupported,
    );
    expect(after, hasLength(unsupported.length + 1));
  });

  test(
    'quarantined records are retained by a direct save with no initial load',
    () async {
      final bad = {'id': 'broken', 'graph': false};
      await library.writeAsString(
        jsonEncode([
          bad,
          7,
          {'id': 'old'},
        ]),
      );
      await service.saveLibrary([
        {'id': 'new'},
      ]);
      expect(await stored(), [
        bad,
        7,
        {'id': 'new'},
      ]);
      expect(service.quarantinedLibraryEntryCount, 2);
    },
  );

  test(
    'invalid replacement payloads fail without erasing a readable library',
    () async {
      await service.saveLibrary([
        {'id': 'old'},
      ]);
      final contents = await library.readAsString();
      await expectLater(
        service.saveLibrary([
          {'id': false},
        ]),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        service.saveLibrary([
          {'extra': Object()},
        ]),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );
      expect(await library.readAsString(), contents);
      await service.saveLibrary([
        {'id': 'retry'},
      ]);
      expect(await stored(), [
        {'id': 'retry'},
      ]);
    },
  );

  test(
    'external changes cause a conflict until an explicit fresh load',
    () async {
      await service.saveLibrary([
        {'id': 'initial'},
      ]);
      await service.loadLibrary();
      const external = '[{"id":"external","opaque":true}]';
      await library.writeAsString(external);
      await expectLater(
        service.saveLibrary([
          {'id': 'stale'},
        ]),
        throwsA(isA<LibraryConflictException>()),
      );
      expect(await library.readAsString(), external);
      final fresh = await service.loadLibrary();
      await service.saveLibrary([
        ...fresh,
        {'id': 'new'},
      ]);
      expect(await stored(), [
        {'id': 'external', 'opaque': true},
        {'id': 'new'},
      ]);
    },
  );

  test(
    'atomic replacement failures throw, keep the prior file, and permit retry',
    () async {
      await service.saveLibrary([
        {'id': 'old'},
      ]);
      final old = await library.readAsString();
      final io = _LibraryIo()..failRenames = true;
      await IOOverrides.runWithIOOverrides(() async {
        await expectLater(
          service.saveLibrary([
            {'id': 'failed'},
          ]),
          throwsA(isA<FileSystemException>()),
        );
      }, io);
      expect(await library.readAsString(), old);
      expect(
        await library.parent.list().length,
        1,
        reason: 'Staging directories are cleaned after failure',
      );
      await service.saveLibrary([
        {'id': 'retry'},
      ]);
      expect(await stored(), [
        {'id': 'retry'},
      ]);
    },
  );

  test(
    'explicit recovery backs up exact corrupt bytes and unblocks normal saves',
    () async {
      final original = <int>[0xff, 0xfe, 0x7b, 0x22, 0x00];
      await library.writeAsBytes(original, flush: true);
      await expectLater(
        service.loadLibrary(),
        throwsA(isA<FileSystemException>()),
      );
      final backup = await service.recoverLibrary([
        {'id': 'recovered'},
      ]);
      expect(backup, isNotNull);
      expect(backup!.path, isNot(library.path));
      expect(await backup.readAsBytes(), original);
      expect(service.libraryRecoveryBackup?.path, backup.path);
      expect(service.libraryLoadState, LibraryLoadState.loaded);
      expect(service.libraryLoadError, isNull);
      await service.saveLibrary([
        {'id': 'continued'},
      ]);
      expect(await stored(), [
        {'id': 'continued'},
      ]);
      expect(await backup.readAsBytes(), original);
    },
  );

  test(
    'backup failure prevents recovery replacement and remains retryable',
    () async {
      const corrupt = '{broken';
      await library.writeAsString(corrupt);
      await expectLater(service.loadLibrary(), throwsA(isA<FormatException>()));
      final io = _LibraryIo()..failBackupWrites = true;
      await IOOverrides.runWithIOOverrides(() async {
        await expectLater(
          service.recoverLibrary([
            {'id': 'failed'},
          ]),
          throwsA(isA<FileSystemException>()),
        );
      }, io);
      expect(await library.readAsString(), corrupt);
      expect(service.libraryLoadState, LibraryLoadState.failed);
      await expectLater(service.saveLibrary([]), throwsA(isA<StateError>()));
      final backup = await service.recoverLibrary([
        {'id': 'retry'},
      ]);
      expect(await backup!.readAsString(), corrupt);
      expect(await stored(), [
        {'id': 'retry'},
      ]);
    },
  );

  test(
    'recovery replacement failure retains both source and completed backup',
    () async {
      const corrupt = '{broken';
      await library.writeAsString(corrupt);
      await expectLater(service.loadLibrary(), throwsA(isA<FormatException>()));
      final io = _LibraryIo()..failRenames = true;
      await IOOverrides.runWithIOOverrides(() async {
        await expectLater(
          service.recoverLibrary([
            {'id': 'failed'},
          ]),
          throwsA(isA<FileSystemException>()),
        );
      }, io);
      expect(await library.readAsString(), corrupt);
      expect(await service.libraryRecoveryBackup!.readAsString(), corrupt);
      expect(service.libraryLoadState, LibraryLoadState.failed);
      await service.recoverLibrary([
        {'id': 'retry'},
      ]);
      expect(await service.loadLibraryStrict(), [
        {'id': 'retry'},
      ]);
    },
  );

  test(
    'loads queue behind pending saves and observe the committed snapshot',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      var first = true;
      service.dispose();
      service = ConfigService(
        supportDirectory: () async {
          if (first) {
            first = false;
            entered.complete();
            await release.future;
          }
          return root;
        },
      );
      final saving = service.saveLibrary([
        {'id': 'pending'},
      ]);
      await entered.future;
      final loading = service.loadLibrary();
      release.complete();
      await saving;
      expect(await loading, [
        {'id': 'pending'},
      ]);
    },
  );
}
