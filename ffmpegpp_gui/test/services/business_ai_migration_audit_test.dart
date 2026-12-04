import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/ai_credential_store.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/legacy_ai_key_decoder.dart';
import 'package:flutter_test/flutter_test.dart';

class _Credentials extends AiCredentialStore {
  int saves = 0;
  @override
  Future<void> restore(AppConfig config) async {}

  @override
  Future<bool> save(AppConfig config, {bool migrationOnly = false}) async {
    saves++;
    return true;
  }
}

void main() {
  test('undecodable legacy ciphertext is not an empty credential', () {
    for (final stored in ['enc:invalid', 'enc2:invalid']) {
      expect(() => LegacyAiKeyDecoder.decode(stored), throwsFormatException);
    }
    expect(LegacyAiKeyDecoder.decode('plain-key'), 'plain-key');
    expect(LegacyAiKeyDecoder.decode(''), isEmpty);
  });

  test('a missing former temporary salt is reported as a decode failure', () async {
    final root = await Directory.systemTemp.createTemp('business-legacy-salt-');
    try {
      final stored =
          'enc2:${base64Encode(List.filled(16, 1))}:${base64Encode([2, 3, 4])}';
      IOOverrides.runZoned(
        () => expect(
          () => LegacyAiKeyDecoder.decode(stored),
          throwsFormatException,
        ),
        getSystemTempDirectory: () => root,
      );
    } finally {
      await root.delete(recursive: true);
    }
  });

  for (final field in ['global', 'profile', 'rotating']) {
    test(
      'failed $field migration preserves the source on later saves',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'business-ai-migration-',
        );
        final directory = Directory('${root.path}/ffmpegpp_gui');
        await directory.create();
        final file = File('${directory.path}/settings.json');
        final contents = jsonEncode({
          'language': 'en',
          if (field == 'global') 'ai_api_key': 'enc2:invalid',
          'ai_profiles': [
            {
              'id': 'profile',
              if (field == 'profile') 'api_key': 'enc2:invalid',
              if (field == 'rotating') 'api_keys': ['enc2:invalid'],
            },
          ],
        });
        await file.writeAsString(contents);
        final credentials = _Credentials();
        final service = ConfigService(
          credentialStore: credentials,
          supportDirectory: () async => root,
        );
        try {
          await service.load();
          expect(service.persistenceError, isNotNull);
          await service.update((config) => config..darkMode = false);
          await service.flush();
          expect(credentials.saves, 0);
          expect(await file.readAsString(), contents);
        } finally {
          service.dispose();
          await service.flush();
          await root.delete(recursive: true);
        }
      },
    );
  }
}
