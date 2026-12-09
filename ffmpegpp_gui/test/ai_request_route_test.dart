import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_contributions.dart';
import 'package:ffmpegpp_gui/services/ai_request_route.dart';
import 'package:flutter_test/flutter_test.dart';

PluginAiCatalog catalog() => PluginAiCatalog.fromJson({
  'kind': 'ffmpegpp.ai-config',
  'schema_version': 1,
  'bundle_id': 'relay',
  'profiles': [
    {
      'source_id': 'relay',
      'profile': {
        'name': 'Relay',
        'provider': 'openai',
        'api_url': 'https://relay.example/v1',
        'models': [
          {'id': 'new-model'},
        ],
      },
    },
  ],
});
AppConfig configured() => AppConfig(
  aiApiKey: 'GLOBAL-KEY',
  aiApiUrl: 'https://original.example/v1/chat/completions',
  aiModel: 'original-model',
);

void main() {
  test('importing disabled profiles preserves the existing legacy route', () {
    final config = configured();
    catalog().preview(config).applyTo(config);
    expect(config.aiProfiles.single.enabled, isFalse);
    expect(config.aiProfiles.single.effectiveKeys, isEmpty);
    expect(config.activeAiProfileId, isEmpty);
    expect(aiRequestModel(config), 'original-model');
    expect(aiRequestModelOptions(config, null), ['original-model']);
    expect(aiRequestKey(config), 'GLOBAL-KEY');
    expect(
      aiRequestUrl(config),
      'https://original.example/v1/chat/completions',
    );
  });
  test('enabled imported routes cannot borrow legacy credentials for chat or title', () {
    final config = configured();
    catalog().preview(config).applyTo(config);
    final imported = config.aiProfiles.single..enabled = true;
    config.activeAiProfileId = imported.id;
    expect(aiRequestKey(config, profile: imported), isEmpty);
    expect(aiRequestUrl(config, profile: imported), 'https://relay.example/v1');
    imported.apiKey = 'RELAY-KEY';
    expect(aiRequestKey(config, profile: imported), 'RELAY-KEY');
    expect(aiRequestModel(config, profile: imported), 'new-model');
  });
  test('invalid or disabled explicit selections never fall back to global credentials', () {
    final config = configured()..activeAiProfileId = 'removed-profile';
    expect(aiRequestKey(config), isEmpty);
    expect(aiRequestModel(config), isEmpty);
    expect(aiRequestUrl(config), isEmpty);
    final disabled = AiProfile(
      id: 'off',
      enabled: false,
      apiKey: 'PROFILE-KEY',
      apiUrl: 'https://other.example',
      models: [AiModelEntry(id: 'other')],
    );
    expect(aiRequestKey(config, profile: disabled), isEmpty);
    expect(aiRequestModel(config, profile: disabled), isEmpty);
    expect(aiRequestUrl(config, profile: disabled), isEmpty);
  });
  test('rotation stays within the profile and explicit default route can be chosen', () {
    final config = configured()..activeAiProfileId = 'p';
    final profile = AiProfile(
      id: 'p',
      multiKeyEnabled: true,
      apiKeys: ['A', 'B'],
    );
    expect(aiRequestKey(config, profile: profile, rotation: 3), 'B');
    expect(aiRequestKey(config, selectedProfileId: ''), 'GLOBAL-KEY');
    expect(aiRequestModel(config, selectedProfileId: ''), 'original-model');
  });
}
