import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/ai_model_discovery.dart';
import 'package:ffmpegpp_gui/services/ai_settings_validation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('AI endpoint validation', () {
    test(
      'allows HTTPS and keyless local HTTP, rejects malformed addresses',
      () {
        for (final url in [
          'https://gateway.example/api/v2',
          'http://localhost:11434/v1',
          'http://[::1]:8080/v1',
        ]) {
          expect(aiHttpUrlError(url, isZh: false), isNull, reason: url);
        }
        for (final url in [
          '',
          'api.example/v1',
          'file:///tmp/api',
          'https://',
          'https://api.example:bad',
          'https://api.example:99999',
          'https://api.example/a b',
          'https://api.example/#ignored',
        ]) {
          expect(aiHttpUrlError(url, isZh: false), isNotNull, reason: url);
        }
        expect(aiHttpUrlError('', isZh: false, allowEmpty: true), isNull);
      },
    );

    test('accepts a full legacy endpoint only when request path is empty', () {
      final profile = AiProfile(
        apiUrl: 'https://gateway.example/chat/completions?api-version=1',
      );
      expect(aiProfileError(profile, isZh: false), isNull);
      profile.apiPath = '/chat/completions';
      expect(aiProfileError(profile, isZh: false), contains('query'));
      profile.apiUrl = 'https://gateway.example/v1';
      profile.apiPath = 'https://other.example/chat/completions';
      expect(aiProfileError(profile, isZh: false), contains('relative'));
    });

    test('only standard request paths change when toggling protocol', () {
      final profile = AiProfile(apiPath: '/chat/completions');
      setAiProfileResponsesApi(profile, true);
      expect(profile.apiPath, '/responses');
      setAiProfileResponsesApi(profile, false);
      expect(profile.apiPath, '/chat/completions');
      setAiProfileProtocol(profile, 'anthropic');
      expect(profile.apiPath, '/messages');
      expect(profile.useResponsesApi, isFalse);
      setAiProfileResponsesApi(profile, true);
      expect(profile.useResponsesApi, isFalse);
      expect(profile.apiPath, '/messages');
    });

    test('custom paths and other draft settings survive mode changes', () {
      for (final path in [
        '/tenant/responses/custom',
        '/custom/chat/completions',
        '/custom/messages',
      ]) {
        final profile = AiProfile(
          apiPath: path,
          apiUrl: 'https://custom.example/v2',
          apiKey: 'private-key',
        );
        setAiProfileResponsesApi(profile, true);
        expect(profile.apiPath, path);
        setAiProfileResponsesApi(profile, false);
        expect(profile.apiPath, path);
        setAiProfileProtocol(profile, 'anthropic');
        expect(profile.apiPath, path);
        expect(profile.apiUrl, 'https://custom.example/v2');
        expect(profile.apiKey, 'private-key');
      }
    });

    test('validates generation budgets without changing stored values', () {
      final profile = AiProfile(contextWindow: 4096, maxTokens: 4096);
      expect(aiProfileError(profile, isZh: false), contains('smaller'));
      expect(profile.maxTokens, 4096);
      profile.maxTokens = 2048;
      expect(aiProfileError(profile, isZh: false), isNull);
      profile.temperature = double.nan;
      expect(aiProfileError(profile, isZh: false), contains('Temperature'));
      for (final value in ['abc', '0', '-1', '1.5']) {
        expect(aiOptionalTokenLimitError(value, isZh: false), isNotNull);
      }
      expect(aiOptionalTokenLimitError('  ', isZh: false), isNull);
      expect(aiOptionalTokenLimitError('8192', isZh: false), isNull);
    });

    test(
      'rejects malformed or duplicate headers instead of dropping lines',
      () {
        expect(
          parseAiCustomHeaders(
            'X-Title: demo\nHTTP-Referer: https://example.com:8443\n',
            isZh: false,
          ),
          {'X-Title': 'demo', 'HTTP-Referer': 'https://example.com:8443'},
        );
        for (final text in [
          'missing colon',
          'Bad Name: value',
          'X-Key: first\nx-key: second',
          'X-Key: value\rInjected: value',
        ]) {
          expect(
            () => parseAiCustomHeaders(text, isZh: false),
            throwsFormatException,
          );
        }
        expect(parseAiCustomHeaders('', isZh: false), isEmpty);
      },
    );
  });

  test(
    'legacy full endpoint protocol switches preserve query and avoid duplicate paths',
    () {
      final profile = AiProfile(
        apiUrl: 'https://gateway.example/tenant/v2/responses?version=7',
        useResponsesApi: true,
      );
      setAiProfileResponsesApi(profile, false);
      expect(profile.apiPath, isEmpty);
      expect(
        profile.effectiveUrl,
        'https://gateway.example/tenant/v2/chat/completions?version=7',
      );
      setAiProfileProtocol(profile, 'anthropic');
      expect(
        profile.effectiveUrl,
        'https://gateway.example/tenant/v2/messages?version=7',
      );
      expect(profile.apiPath, isEmpty);
      final custom = AiProfile(
        apiUrl: 'https://gateway.example/custom/responses/handler?version=7',
      );
      setAiProfileResponsesApi(custom, true);
      setAiProfileResponsesApi(custom, false);
      expect(
        custom.effectiveUrl,
        'https://gateway.example/custom/responses/handler?version=7',
      );
      expect(custom.apiPath, isEmpty);
    },
  );

  group('AI model discovery', () {
    test(
      'Chat, Responses and Anthropic use the same versioned models root',
      () {
        for (final endpoint in [
          'chat/completions',
          'responses',
          'messages',
          'tenant/custom/response-handler',
        ]) {
          final profile = AiProfile(
            apiUrl: 'https://gateway.example/tenant/v2',
            apiPath: '/$endpoint',
          );
          expect(
            aiModelListUri(profile).toString(),
            'https://gateway.example/tenant/v2/models',
          );
        }
        expect(
          aiModelListUri(
            AiProfile(
              provider: 'anthropic',
              apiUrl: 'https://example.com',
              apiPath: '/messages',
            ),
          ).path,
          '/v1/models',
        );
        expect(
          aiModelListUri(
            AiProfile(apiUrl: 'https://example.com/v1/responses/?version=2'),
          ).toString(),
          'https://example.com/v1/models?version=2',
        );
      },
    );

    test(
      'draft request uses its key, headers and URL without mutation',
      () async {
        final profile = AiProfile(
          apiUrl: 'https://draft.example/v1',
          apiPath: '/responses',
          apiKey: 'unused',
          multiKeyEnabled: true,
          apiKeys: ['draft-key'],
          customHeaders: {'authorization': 'custom-auth', 'X-Draft': 'yes'},
        );
        final original = profile.toJson();
        final client = MockClient((request) async {
          expect(request.url.toString(), 'https://draft.example/v1/models');
          expect(request.headers['authorization'], 'custom-auth');
          expect(request.headers['X-Draft'], 'yes');
          return http.Response('{"data":[{"id":"provider-model"}]}', 200);
        });
        addTearDown(client.close);
        final response = await requestAiModelList(profile, client: client);
        expect(decodeAiModelIds(response.body), ['provider-model']);
        expect(profile.toJson(), original);
      },
    );

    test('keyless local discovery does not add a fake Bearer header', () async {
      final profile = AiProfile(
        apiUrl: 'http://localhost:11434/v1',
        apiPath: '/chat/completions',
      );
      final client = MockClient((request) async {
        expect(
          request.headers.keys.map((s) => s.toLowerCase()),
          isNot(contains('authorization')),
        );
        return http.Response('{"data":[]}', 200);
      });
      addTearDown(client.close);
      expect(
        (await requestAiModelList(profile, client: client)).statusCode,
        200,
      );
    });

    test(
      'models response filters malformed entries and never invents models',
      () {
        expect(
          decodeAiModelIds(
            '{"data":[{"id":"b"},{"id":"a"},{"id":"b"},{"id":""},{"id":2},null]}',
          ),
          ['a', 'b'],
        );
        expect(decodeAiModelIds('{"data":[]}'), isEmpty);
        expect(
          () => decodeAiModelIds('{"error":"unauthorized"}'),
          throwsFormatException,
        );
      },
    );
  });
}
