import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_language_pack.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:ffmpegpp_gui/theme/app_strings.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> language({String locale = 'ja', String fallback = 'en'}) =>
    {
      'kind': 'ffmpegpp.language',
      'schema_version': 1,
      'locale': locale,
      'name': '日本語',
      'fallback': fallback,
      'strings': {'settingsTitle': '設定', 'navProjects': 'プロジェクト'},
    };

void main() {
  tearDown(() => PluginLanguageRegistry.instance.replace([]));

  test('detached window mirror receives active translations and clears disabled packs', () {
    final mirror = MirrorAppState(send: (method, [args]) async => null);
    mirror.hydrate({
      'config': AppConfig(language: 'ja').toJson(),
      'languagePack': language(),
    });
    expect(mirror.appLocale, 'ja');
    expect(AppStrings.of(mirror.config.language).settingsTitle, '設定');
    mirror.hydrate({
      'config': AppConfig(language: 'ja').toJson(),
      'languagePack': null,
    });
    expect(mirror.appLocale, 'en');
    expect(AppStrings.of(mirror.config.language).settingsTitle, 'Settings');
    mirror.dispose();
  });

  test('detached locale chain preserves per-field parent fallback', () {
    final registry = PluginLanguageRegistry.instance;
    registry.replace([
      PluginLanguagePack.fromJson({
        ...language(),
        'strings': {'cancel': 'キャンセル'},
      }),
      PluginLanguagePack.fromJson(language(locale: 'ja-JP')),
    ]);
    final state = AppState();
    state.config.language = 'ja-JP';
    final snapshot = state.activeLanguagePackSnapshots;
    expect(AppStrings.of(state.config.language).cancel, 'キャンセル');
    registry.replace([]);
    final mirror = MirrorAppState(send: (method, [args]) async => null);
    mirror.hydrate({
      'config': state.config.toJson(),
      'languagePacks': snapshot,
    });
    expect(AppStrings.of(mirror.config.language).cancel, 'キャンセル');
    expect(AppStrings.of(mirror.config.language).settingsTitle, '設定');
    mirror.dispose();
    state.dispose();
  });

  test(
    'plugin node titles resolve explicit locale from preserved declarations',
    () {
      final definition = PluginNodeDefinition.fromJson({
        'id': 'test',
        'name': 'Default title',
        'fun': '',
        'IsLogic': false,
        'IO': {'inputs': 1, 'outputs': 1},
        'output_type': 'video',
        'localizations': {
          'ja': {'name': '動画'},
          'zh': {'name': '视频'},
        },
      });
      final node = PipelineNode(
        id: 'node',
        type: PipelineStepType.plugin,
        params: {
          '_plugin': {
            'id': 'org.example.plugin',
            'node': 'test',
            'version': '1.0.0',
            'schema_version': 1,
            'snapshot': definition.toJson(),
          },
        },
      );
      expect(node.displayLabel('en', pluginLocale: 'ja-JP'), '動画');
      expect(node.displayLabel('en', pluginLocale: 'zh'), '视频');
    },
  );

  test('active language packs extend choices, translate app strings, and fall back per field', () {
    final registry = PluginLanguageRegistry.instance;
    registry.replace([PluginLanguagePack.fromJson(language())]);
    expect(registry.options['ja'], '日本語');
    expect(AppStrings.of('ja').settingsTitle, '設定');
    expect(AppStrings.of('ja-JP').navProjects, 'プロジェクト');
    expect(AppStrings.of('ja').cancel, AppStrings.en.cancel);
    registry.replace([]);
    expect(registry.options.containsKey('ja'), isFalse);
    expect(AppStrings.of('ja').settingsTitle, 'Settings');
  });

  test('traditional Chinese can fall back to Chinese and RTL is declared', () {
    final registry = PluginLanguageRegistry.instance;
    registry.replace([
      PluginLanguagePack.fromJson(language(locale: 'zh_hant', fallback: 'zh')),
      PluginLanguagePack.fromJson({
        ...language(locale: 'ar'),
        'direction': 'rtl',
      }),
    ]);
    expect(registry.options.containsKey('zh-Hant'), isTrue);
    expect(AppStrings.of('zh-Hant-TW').cancel, '取消');
    expect(registry.isRtl('ar'), isTrue);
    expect(registry.isRtl('ja'), isFalse);
  });

  test('first active pack wins deterministically without merging unrelated declarations', () {
    final registry = PluginLanguageRegistry.instance;
    final pack = PluginLanguagePack.fromJson(language());
    registry.replace([
      pack,
      PluginLanguagePack.fromJson({
        ...language(),
        'strings': {'settingsTitle': 'Other'},
      }),
    ]);
    expect(AppStrings.of('ja').settingsTitle, '設定');
    final revision = registry.revision;
    registry.replace([pack]);
    expect(registry.revision, revision);
  });

  test('malformed locales, extra fields, huge text and unsupported fallbacks are rejected', () {
    for (final bad in [
      {...language(), 'locale': '../ja'},
      {...language(), 'locale': 'ja\n'},
      {...language(), 'schema_version': 1.0},
      {...language(), 'fallback': 'missing'},
      {...language(), 'direction': 'sideways'},
      {...language(), 'script': 'run'},
      {
        ...language(),
        'strings': {'settingsTitle': 42},
      },
      {
        ...language(),
        'strings': {'settingsTitle': 'x' * 8193},
      },
    ]) {
      expect(() => PluginLanguagePack.fromJson(bad), throwsFormatException);
    }
  });

  test('manifest language declarations and all new contributions survive snapshots', () {
    final manifest = PluginManifest.fromJson({
      'format_version': 1,
      'api_version': 1,
      'app_version': '*',
      'id': 'org.example.language',
      'Basic_info': {
        'Name': 'Languages',
        'Version': '1.0.0',
        'IsPreview': false,
        'Summary': '',
      },
      'languages': ['zh_hant', 'ja'],
      'language_packs': [language()],
      'icon_packs': [],
      'skill_packs': [],
    });
    expect(manifest.supportedLanguages, ['zh-Hant', 'ja']);
    final copy = PluginManifest.fromJson(manifest.withNodes([]).toJson());
    expect(copy.languagePacks.single['locale'], 'ja');
    expect(
      () => PluginManifest.fromJson({
        ...manifest.toJson(),
        'languages': ['zh_hant', 'zh-Hant'],
      }),
      throwsFormatException,
    );
    final restored = AppConfig.fromJson(
      AppConfig(
        language: 'ja',
        pluginLanguage: 'zh-Hant',
        iconPackId: 'org.example.icons/base',
        agentSkills: [
          {'id': 'test'},
        ],
      ).toJson(),
    );
    expect(restored.language, 'ja');
    expect(restored.pluginLanguage, 'zh-Hant');
    expect(restored.iconPackId, 'org.example.icons/base');
    expect(restored.agentSkills.single['id'], 'test');
    expect(AppConfig.fromJson({}).pluginLanguage, isEmpty);
  });
}
