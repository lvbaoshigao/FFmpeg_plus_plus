import 'dart:convert';

import 'package:ffmpegpp_gui/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'release sidecars cannot shadow the matching platform installer',
    () async {
      final requested = <String>[];
      final hash = List.filled(64, 'a').join();
      final packages = [
        'FFmpeg++_setup.exe',
        'FFmpeg++_macOS.dmg',
        'ffmpegpp_amd64.deb',
        'ffmpegpp_arm64.deb',
        'app-release.apk',
      ];
      final result = await http.runWithClient(
        () => checkForUpdate(
          preferLanzou: false,
          source: UpdateSourceChoice.github,
        ),
        () => MockClient((request) async {
          requested.add(request.url.toString());
          if (request.url.host == 'api.github.com') {
            return http.Response(
              jsonEncode({
                'tag_name': 'v99.0.0',
                'body': 'Release notes',
                'assets': [
                  for (final suffix in ['.sha256', '.asc', ''])
                    for (final name in packages)
                      {
                        'name': '$name$suffix',
                        'browser_download_url':
                            'https://downloads.example/$name$suffix',
                      },
                ],
              }),
              200,
            );
          }
          expect(request.url.path, endsWith('.sha256'));
          return http.Response('$hash  installer', 200);
        }),
      );
      expect(result.error, isNull);
      expect(result.hasUpdate, isTrue);
      expect(
        packages.any((name) => result.downloadUrl!.endsWith(name)),
        isTrue,
      );
      expect(result.downloadSha256, hash);
      expect(requested, hasLength(2));
      expect(requested.last, '${result.downloadUrl}.sha256');
    },
  );

  test('release containing only sidecars has no installer URL', () async {
    final result = await http.runWithClient(
      () => checkForUpdate(
        preferLanzou: false,
        source: UpdateSourceChoice.github,
      ),
      () => MockClient(
        (_) async => http.Response(
          jsonEncode({
            'tag_name': 'v99.0.0',
            'assets': [
              for (final name in [
                'app_setup.exe',
                'app.dmg',
                'app_amd64.deb',
                'app_arm64.deb',
                'app.apk',
              ])
                {
                  'name': '$name.sha256',
                  'browser_download_url':
                      'https://downloads.example/$name.sha256',
                },
            ],
          }),
          200,
        ),
      ),
    );
    expect(result.error, isNull);
    expect(result.downloadUrl, isNull);
    expect(result.downloadSha256, isNull);
  });
}
