import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../models/models.dart';
import 'ai_settings_validation.dart';

/// Uses a draft snapshot without changing AppConfig or selecting a model.
Future<http.Response> requestAiModelList(
  AiProfile profile, {
  http.Client? client,
}) async {
  final ownClient = client == null;
  if (client == null) {
    final transport = HttpClient();
    final proxy = profile.proxyUrl.trim();
    if (proxy.isNotEmpty) {
      final uri = Uri.parse(proxy);
      transport.findProxy = (_) => 'PROXY ${uri.host}:${uri.port}';
    }
    client = IOClient(transport);
  }
  try {
    return await client
        .get(aiModelListUri(profile), headers: aiModelListHeaders(profile))
        .timeout(const Duration(seconds: 10));
  } finally {
    if (ownClient) client.close();
  }
}

/// A failed discovery must not install guessed model IDs into the user's list.
List<String> decodeAiModelIds(String body) {
  final json = jsonDecode(body);
  if (json is! Map || json['data'] is! List) {
    throw const FormatException('Expected a models response with a data list');
  }
  final ids = <String>{};
  for (final entry in json['data'] as List) {
    if (entry is! Map || entry['id'] is! String) continue;
    final id = (entry['id'] as String).trim();
    if (id.isNotEmpty) ids.add(id);
  }
  return ids.toList()..sort();
}
