import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final history in [false, true]) {
    final name = history ? 'task history' : 'configuration library';
    Future<void> save(ConfigService service, List<Map<String, dynamic>> data) =>
        history ? service.saveTaskHistory(data) : service.saveLibrary(data);
    Future<List<Map<String, dynamic>>> load(ConfigService service) =>
        history ? service.loadTaskHistory() : service.loadLibrary();

    test('$name concurrent saves keep the newest invocation', () async {
      final root = await Directory.systemTemp.createTemp('save_order_');
      final firstLookup = Completer<Directory>();
      final firstStarted = Completer<void>();
      var lookups = 0;
      final service = ConfigService(
        supportDirectory: () {
          if (++lookups == 1) {
            firstStarted.complete();
            return firstLookup.future;
          }
          return Future.value(root);
        },
      );
      addTearDown(() async {
        service.dispose();
        await root.delete(recursive: true);
      });
      final older = save(service, [
        {'value': 'older'},
      ]);
      await firstStarted.future;
      final newer = save(service, [
        {'value': 'newer'},
      ]);
      // If a newer write can overtake the blocked lookup, finish it first.
      await Future<void>.delayed(Duration.zero);
      if (lookups > 1) await newer;
      firstLookup.complete(root);
      await Future.wait([older, newer]);

      expect(await load(service), [
        {'value': 'newer'},
      ]);
    });

    test('$name saves a deep snapshot taken before directory lookup', () async {
      final root = await Directory.systemTemp.createTemp('save_snapshot_');
      final directory = Completer<Directory>();
      final lookupStarted = Completer<void>();
      final service = ConfigService(
        supportDirectory: () {
          if (!lookupStarted.isCompleted) lookupStarted.complete();
          return directory.future;
        },
      );
      addTearDown(() async {
        service.dispose();
        await root.delete(recursive: true);
      });
      final entries = <Map<String, dynamic>>[
        {
          'nested': {'value': 'original'},
        },
      ];
      final saved = save(service, entries);
      await lookupStarted.future;
      (entries.single['nested'] as Map)['value'] = 'edited';
      entries.add({'value': 'added later'});
      directory.complete(root);
      await saved;

      expect(await load(service), [
        {
          'nested': {'value': 'original'},
        },
      ]);
    });

    test('$name continues saving after an earlier failure', () async {
      final root = await Directory.systemTemp.createTemp('save_recovery_');
      var lookups = 0;
      final service = ConfigService(
        supportDirectory: () async {
          if (++lookups == 1) throw const FileSystemException('unavailable');
          return root;
        },
      );
      addTearDown(() async {
        service.dispose();
        await root.delete(recursive: true);
      });
      final failing = save(service, [
        {'value': 'failed'},
      ]);
      final checkedFailure = history
          ? failing
          : expectLater(failing, throwsA(isA<FileSystemException>()));
      final retry = save(service, [
        {'value': 'recovered'},
      ]);
      await Future.wait([checkedFailure, retry]);
      expect(await load(service), [
        {'value': 'recovered'},
      ]);
    });
  }
}
