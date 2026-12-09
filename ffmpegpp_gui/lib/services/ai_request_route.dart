import '../models/models.dart';

bool _routeAvailable(AppConfig config, AiProfile? profile, String? selectedId) {
  final requested = selectedId ?? config.activeAiProfileId;
  if (profile == null) return requested.isEmpty;
  return profile.enabled && (requested.isEmpty || requested == profile.id);
}

/// Credentials stay with the chosen endpoint for both chat and title requests.
/// A named profile without keys never inherits the global/default credential.
String aiRequestKey(
  AppConfig config, {
  AiProfile? profile,
  String? selectedProfileId,
  int rotation = 0,
}) {
  if (!_routeAvailable(config, profile, selectedProfileId)) return '';
  if (profile == null) return config.aiApiKey;
  final keys = profile.effectiveKeys;
  if (keys.isEmpty) return '';
  return keys[rotation % keys.length];
}

/// Empty active ID selects the legacy route, even with disabled imported entries.
/// Missing explicit profiles fail shut instead of selecting another provider.
String aiRequestModel(
  AppConfig config, {
  AiProfile? profile,
  String? selectedProfileId,
  String? sessionModel,
}) {
  if (!_routeAvailable(config, profile, selectedProfileId)) return '';
  if (sessionModel?.isNotEmpty == true) return sessionModel!;
  if (profile != null) {
    final ids = profile.models
        .where((model) => model.enabled)
        .map((model) => model.id.trim())
        .where((id) => id.isNotEmpty)
        .toList();
    if (ids.contains(profile.model)) return profile.model;
    return ids.firstOrNull ?? '';
  }
  if (config.aiApiKey.trim().isEmpty || config.aiApiUrl.trim().isEmpty) {
    return '';
  }
  return config.aiModel;
}

/// Shared menu candidates keep the explicitly selected legacy model visible.
List<String> aiRequestModelOptions(AppConfig config, AiProfile? active) {
  final models = <String>[];
  void add(String id) {
    final value = id.trim();
    if (value.isNotEmpty && !models.contains(value)) models.add(value);
  }

  if (active != null && active.enabled) {
    for (final model in active.models.where((model) => model.enabled)) {
      add(model.id);
    }
  }
  if (config.activeAiProfileId.isEmpty) {
    add(aiRequestModel(config, selectedProfileId: ''));
  }
  for (final profile in config.aiProfiles.where((profile) => profile.enabled)) {
    for (final model in profile.models.where((model) => model.enabled)) {
      add(model.id);
    }
  }
  return models;
}

String aiRequestUrl(
  AppConfig config, {
  AiProfile? profile,
  String? selectedProfileId,
}) {
  if (!_routeAvailable(config, profile, selectedProfileId)) return '';
  return profile == null ? config.aiApiUrl : profile.effectiveUrl;
}
