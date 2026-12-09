import 'dart:convert';
import 'dart:typed_data';

import 'package:ffmpegpp_gui/plugins/plugin_marketplace.dart';
import 'package:ffmpegpp_gui/plugins/plugin_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const commit = '0123456789abcdef0123456789abcdef01234567';
const pluginId = 'org.example.icon-pack';

class SourceClient extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aKdQAAAAASUVORK5CYII=',
  );
  final manifest = <String, dynamic>{
    'format_version': 1,
    'api_version': 1,
    'app_version': '*',
    'id': pluginId,
    'Basic_info': {
      'Name': 'Icons',
      'Version': '1.0.0',
      'IsPreview': false,
      'Summary': 'Example',
    },
    'required_capabilities': ['icon_packs.v1'],
    'icon_packs': [
      {
        'kind': 'ffmpegpp.icon-pack',
        'schema_version': 1,
        'id': 'test',
        'name': 'Icons',
        'icons': {
          'settings': 'icons/settings.png',
          'player-play': 'icons/settings.png',
        },
      },
    ],
  };
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    if (request.url.host == 'api.github.com') {
      return http.StreamedResponse(const Stream<List<int>>.empty(), 404);
    }
    final Uint8List data;
    if (request.url.path.endsWith('manifest.json')) {
      data = Uint8List.fromList(utf8.encode(jsonEncode(manifest)));
    } else {
      expect(request.url.path, '/example/icons/$commit/icons/settings.png');
      data = png;
    }
    return http.StreamedResponse(
      Stream.value(data),
      200,
      contentLength: data.length,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'pinned marketplace source includes all declared icon pack resources once',
    () async {
      final client = SourceClient();
      final market = PluginMarketplace(client: client);
      addTearDown(market.dispose);
      final module = PluginMarketModule.fromJson({
        'schema_version': 1,
        'id': pluginId,
        'name': 'Icons',
        'summary': 'A data plugin',
        'author': {'name': 'Example'},
        'version': '1.0.0',
        'license': 'MIT',
        'api_version': 1,
        'app_version': '*',
        'tags': ['icons'],
        'source': {
          'repo': 'https://github.com/example/icons.git',
          'commit': commit,
          'path': '.',
        },
      });
      final contents = decodePluginPackage(
        await market.downloadPackage(module),
      );
      expect(contents.files.keys.toSet(), {
        'manifest.json',
        'icons/settings.png',
      });
      expect(contents.files['icons/settings.png'], client.png);
      expect(
        client.requests
            .where((request) => request.url.path.endsWith('settings.png'))
            .length,
        1,
      );
    },
  );
}
