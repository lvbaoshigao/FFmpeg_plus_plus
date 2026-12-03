import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/ai_credential_store.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _Credentials extends AiCredentialStore {
  @override
  Future<void> restore(AppConfig config) async {}
  @override
  Future<bool> save(AppConfig config, {bool migrationOnly = false}) async =>
      true;
}

class _InterruptedFile implements File {
  _InterruptedFile(this.file);
  final File file;
  @override
  String get path => file.path;
  @override
  Directory get parent => file.parent;
  @override
  Future<String> readAsString({Encoding encoding = utf8}) =>
      file.readAsString(encoding: encoding);
  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    await file.writeAsString(
      contents.substring(0, 3),
      mode: mode,
      encoding: encoding,
      flush: flush,
    );
    throw const FileSystemException('Interrupted write');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _InterruptedWrites extends IOOverrides {
  @override
  File createFile(String path) => _InterruptedFile(super.createFile(path));
}

void main() {
  late Directory root;
  late ConfigService service;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('settings_persistence_');
    service = ConfigService(
      credentialStore: _Credentials(),
      supportDirectory: () async => root,
    );
    await service.load();
  });
  tearDown(() async {
    // Failed writes remain dirty; retry before synchronous disposal.
    await service.flush();
    service.dispose();
    await root.delete(recursive: true);
  });

  for (final kind in ['settings', 'library', 'history']) {
    test(
      '$kind interrupted writes preserve the previous complete file',
      () async {
        final filename = switch (kind) {
          'settings' => 'settings.json',
          'library' => 'config_library.json',
          _ => 'task_history.json',
        };
        final file = File('${root.path}/ffmpegpp_gui/$filename');
        final old = kind == 'settings'
            ? '{"language":"zh"}'
            : '[{"value":"original"}]';
        await file.writeAsString(old);
        await IOOverrides.runWithIOOverrides(() async {
          switch (kind) {
            case 'settings':
              service.config.language = 'en';
              await expectLater(
                service.save(),
                throwsA(isA<FileSystemException>()),
              );
              expect(service.persistenceError, isNotNull);
            case 'library':
              await expectLater(
                service.saveLibrary([
                  {'value': 'replacement'},
                ]),
                throwsA(isA<FileSystemException>()),
              );
            case 'history':
              await service.saveTaskHistory([
                {'value': 'replacement'},
              ]);
          }
        }, _InterruptedWrites());
        expect(await file.readAsString(), old);
        expect((await file.parent.list().toList()).map((entry) => entry.path), [
          file.path,
        ]);
      },
    );
  }

  test(
    'debounced I/O errors are recorded without escaping and flush can retry',
    () async {
      service.dispose();
      var fail = false;
      final failedLookup = Completer<void>();
      service = ConfigService(
        credentialStore: _Credentials(),
        supportDirectory: () async {
          if (fail) {
            if (!failedLookup.isCompleted) failedLookup.complete();
            throw const FileSystemException('Disk unavailable');
          }
          return root;
        },
      );
      await service.load();
      fail = true;
      addTearDown(() => fail = false);
      final uncaught = <Object>[];
      await runZonedGuarded(() async {
        await service.update((config) => config..language = 'en');
        await failedLookup.future;
        await Future<void>.delayed(Duration.zero);
      }, (error, stack) => uncaught.add(error));
      expect(uncaught, isEmpty);
      expect(service.persistenceError, isNotNull);
      fail = false;
      await service.flush();
      expect(service.persistenceError, isNull);
      final stored = jsonDecode(
        await File('${root.path}/ffmpegpp_gui/settings.json').readAsString(),
      ) as Map;
      expect(stored['language'], 'en');
    },
  );
}
