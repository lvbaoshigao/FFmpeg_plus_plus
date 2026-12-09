import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/plugins/plugin_contributions.dart';
import 'package:ffmpegpp_gui/plugins/plugin_skill_pack.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/extension_import_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _ImportState extends AppState {
  @override
  final AppConfig config = AppConfig(language: 'en');
  int saves = 0;
  bool failSave = false;

  @override
  Future<void> updateConfigAndFlush(
    AppConfig Function(AppConfig) transform,
  ) async {
    if (failSave) throw StateError('Simulated disk failure');
    transform(config);
    saves++;
    notifyListeners();
  }
}

PluginSkillPack _skills() => PluginSkillPack.fromJson({
  'kind': 'ffmpegpp.agent-skills',
  'schema_version': 1,
  'id': 'editing',
  'name': 'Editing skills',
  'skills': [
    {
      'id': 'inspect',
      'name': 'Inspect a graph',
      'description': 'Read the canvas before editing.',
      'instructions': 'Inspect every edge before editing.',
    },
  ],
});

PluginAiCatalog _catalog() => PluginAiCatalog.fromJson({
  'kind': 'ffmpegpp.ai-config',
  'schema_version': 1,
  'bundle_id': 'api-catalog',
  'name': {'en': 'API catalog', 'fr': 'Catalogue des API'},
  'profiles': [
    {
      'source_id': 'relay',
      'profile': {
        'name': 'Imported relay',
        'provider': 'openai',
        'api_url': 'https://relay.example/v1',
        'models': [
          {'id': 'model-a'},
          {'id': 'model-b'},
        ],
      },
    },
  ],
});

_ImportState _state() {
  debugIsMobilePlatformOverride = true;
  addTearDown(() => debugIsMobilePlatformOverride = null);
  final state = _ImportState();
  state.config.cardStyle = 'theme';
  addTearDown(state.dispose);
  return state;
}

Widget _harness(
  _ImportState state, {
  double scale = 1,
  bool dark = false,
  VoidCallback? beforeApply,
  void Function(Object)? onError,
  TextDirection direction = TextDirection.ltr,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: dark ? AppTheme.dark() : AppTheme.light(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
      child: Directionality(textDirection: direction, child: child!),
    ),
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Builder(
          builder: (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextButton(
                key: const ValueKey('preview_skills'),
                onPressed: () async {
                  try {
                    await showSkillPackImport(
                      context,
                      _skills(),
                      beforeApply: beforeApply,
                    );
                  } catch (error) {
                    onError?.call(error);
                  }
                },
                child: const Text('Preview skills'),
              ),
              TextButton(
                key: const ValueKey('preview_api'),
                onPressed: () async {
                  try {
                    await showAiCatalogImport(
                      context,
                      _catalog(),
                      beforeApply: beforeApply,
                    );
                  } catch (error) {
                    onError?.call(error);
                  }
                },
                child: const Text('Preview API'),
              ),
              const ExtensionImportPanel(),
            ],
          ),
        ),
      ),
    ),
  ),
);

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => WidgetController.hitTestWarningShouldBeFatal = true);
  tearDown(() => WidgetController.hitTestWarningShouldBeFatal = false);
  testWidgets(
    'skill preview is inert until confirmation, cancel preserves config',
    (tester) async {
      final state = _state();
      var checks = 0;
      await tester.pumpWidget(_harness(state, beforeApply: () => checks++));
      await _tap(tester, 'preview_skills');
      expect(find.text('Inspect every edge before editing.'), findsOneWidget);
      expect(state.config.agentSkills, isEmpty);
      expect(state.saves, 0);
      expect(checks, 0);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.config.agentSkills, isEmpty);
      await _tap(tester, 'preview_skills');
      await _tap(tester, 'confirm_skill_import');
      expect(checks, 1);
      expect(state.saves, 1);
      expect(state.config.agentSkills.single['enabled'], isFalse);
      expect(find.text('Inspect a graph'), findsOneWidget);
    },
  );

  testWidgets(
    'skills expand, toggle on and off, and delete with confirmation',
    (tester) async {
      final state = _state();
      state.config.agentSkills = _skills().mergeInto([]);
      await tester.pumpWidget(_harness(state));
      await _tap(tester, 'extension_skill_enabled_0');
      expect(state.config.agentSkills.single['enabled'], isTrue);
      await _tap(tester, 'extension_skill_enabled_0');
      expect(state.config.agentSkills.single['enabled'], isFalse);
      await _tap(tester, 'extension_skill_body_0');
      expect(find.text('Inspect every edge before editing.'), findsOneWidget);
      await _tap(tester, 'extension_skill_delete_0');
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.config.agentSkills, hasLength(1));
      await _tap(tester, 'extension_skill_delete_0');
      await _tap(tester, 'confirm_extension_delete');
      expect(state.config.agentSkills, isEmpty);
      expect(state.saves, 3);
    },
  );

  testWidgets(
    'duplicate skill preview keeps the local body and enable choice',
    (tester) async {
      final state = _state();
      state.config.agentSkills = [
        {
          ..._skills().skills.single.toJson(),
          'instructions': 'Local body',
          'enabled': true,
        },
      ];
      await tester.pumpWidget(_harness(state));
      await _tap(tester, 'preview_skills');
      expect(find.text('Keep existing skill'), findsOneWidget);
      final import = tester.widget<FilledButton>(
        find.byKey(const ValueKey('confirm_skill_import')),
      );
      expect(import.onPressed, isNull);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.config.agentSkills.single['instructions'], 'Local body');
      expect(state.config.agentSkills.single['enabled'], isTrue);
      expect(state.saves, 0);
    },
  );

  testWidgets(
    'API preview confirms disabled copy and preserves active provider keys',
    (tester) async {
      final state = _state();
      state.config.aiProfiles = [
        AiProfile(
          id: 'local',
          name: 'Local provider',
          apiKey: 'keep-secret',
          model: 'local-model',
        ),
      ];
      state.config.activeAiProfileId = 'local';
      await tester.pumpWidget(_harness(state));
      await _tap(tester, 'preview_api');
      expect(find.text('https://relay.example/v1'), findsOneWidget);
      expect(find.text('2 models'), findsOneWidget);
      expect(state.config.aiProfiles, hasLength(1));
      expect(find.textContaining('keep-secret'), findsNothing);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.saves, 0);
      await _tap(tester, 'preview_api');
      await _tap(tester, 'confirm_ai_import');
      expect(state.config.aiProfiles, hasLength(2));
      expect(state.config.aiProfiles.first.apiKey, 'keep-secret');
      expect(state.config.aiProfiles.last.enabled, isFalse);
      expect(state.config.aiProfiles.last.apiKey, isEmpty);
      expect(state.config.activeAiProfileId, 'local');
      expect(state.saves, 1);
    },
  );

  testWidgets(
    'API explicit merge adds missing models without replacing key or model settings',
    (tester) async {
      final state = _state();
      state.config.aiProfiles = [
        AiProfile(
          id: 'local',
          name: 'Local relay',
          apiUrl: 'https://relay.example/v1',
          apiKey: 'keep-secret',
          models: [AiModelEntry(id: 'model-a', maxTokens: 77)],
        ),
      ];
      state.config.activeAiProfileId = 'local';
      await tester.pumpWidget(_harness(state));
      await _tap(tester, 'preview_api');
      await _tap(tester, 'extension_ai_target_relay');
      await tester.tap(find.text('Merge into Local relay').last);
      await tester.pumpAndSettle();
      await _tap(tester, 'confirm_ai_import');
      expect(state.config.aiProfiles, hasLength(1));
      expect(state.config.aiProfiles.single.apiKey, 'keep-secret');
      expect(state.config.aiProfiles.single.models.map((m) => m.id), [
        'model-a',
        'model-b',
      ]);
      expect(state.config.aiProfiles.single.models.first.maxTokens, 77);
    },
  );

  testWidgets(
    'confirmation rechecks source and persistence errors are visible',
    (tester) async {
      final state = _state();
      Object? failure;
      await tester.pumpWidget(
        _harness(
          state,
          beforeApply: () => throw StateError('Source disabled'),
          onError: (error) => failure = error,
        ),
      );
      await _tap(tester, 'preview_skills');
      await _tap(tester, 'confirm_skill_import');
      expect(failure, isA<StateError>());
      expect(state.config.agentSkills, isEmpty);
      expect(state.saves, 0);
      expect(
        find.text('Could not save the import. Please try again.'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      state.failSave = true;
      await tester.pumpWidget(
        _harness(state, onError: (error) => failure = error),
      );
      await _tap(tester, 'preview_api');
      await _tap(tester, 'confirm_ai_import');
      expect(state.config.aiProfiles, isEmpty);
      expect(
        find.text('Could not save the import. Please try again.'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'enabling an imported provider preserves the selected legacy route and key',
    (tester) async {
      final state = _state();
      state.config
        ..aiApiKey = 'LEGACY-KEY'
        ..aiApiUrl = 'https://original.example/v1'
        ..aiModel = 'original-model';
      await tester.pumpWidget(_harness(state));
      await _tap(tester, 'preview_api');
      await _tap(tester, 'confirm_ai_import');
      final imported = state.config.aiProfiles.single;
      expect(imported.enabled, isFalse);
      expect(imported.effectiveKeys, isEmpty);
      await _tap(tester, 'extension_api_enabled_${imported.id}');
      expect(state.config.aiProfiles.single.enabled, isTrue);
      expect(state.config.activeAiProfileId, isEmpty);
      expect(state.config.aiApiKey, 'LEGACY-KEY');
      expect(state.config.aiProfiles.single.effectiveKeys, isEmpty);
    },
  );

  testWidgets(
    'API provider toggles and deletion maintain an enabled active fallback',
    (tester) async {
      final state = _state();
      state.config.aiProfiles = [
        AiProfile(id: 'first', name: 'First', apiKey: 'preserved'),
        AiProfile(id: 'second', name: 'Second'),
      ];
      state.config.activeAiProfileId = 'first';
      await tester.pumpWidget(_harness(state));
      await _tap(tester, 'extension_api_enabled_first');
      expect(state.config.aiProfiles.first.enabled, isFalse);
      expect(state.config.aiProfiles.first.apiKey, 'preserved');
      expect(state.config.activeAiProfileId, 'second');
      await _tap(tester, 'extension_api_delete_second');
      await _tap(tester, 'confirm_extension_delete');
      expect(state.config.aiProfiles.map((p) => p.id), ['first']);
      expect(state.config.activeAiProfileId, isEmpty);
      expect(state.saves, 2);
    },
  );

  testWidgets(
    'API catalog name follows plugin language while host controls remain English',
    (tester) async {
      final state = _state();
      state.config.pluginLanguage = 'fr';
      await tester.pumpWidget(_harness(state));
      await _tap(tester, 'preview_api');
      expect(find.text('Catalogue des API'), findsOneWidget);
      expect(find.text('Preview API import'), findsOneWidget);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.saves, 0);
    },
  );

  for (final scenario in [
    (width: 320.0, scale: 2.0, dark: false, direction: TextDirection.ltr),
    (width: 1000.0, scale: 1.0, dark: true, direction: TextDirection.rtl),
  ]) {
    testWidgets(
      'panel and preview reflow at ${scenario.width}, ${scenario.scale}x text',
      (tester) async {
        tester.view
          ..physicalSize = Size(scenario.width, 800)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final state = _state();
        state.config.agentSkills = [
          {
            ..._skills().skills.single.toJson(),
            'name': 'Long skill name with additional readable information',
            'description': '说明文字 with emoji 🎬 and a long description that wraps with large text.',
          },
        ];
        await tester.pumpWidget(
          _harness(
            state,
            scale: scenario.scale,
            dark: scenario.dark,
            direction: scenario.direction,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _tap(tester, 'preview_skills');
        expect(
          find.byKey(const ValueKey('confirm_skill_import')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Cancel').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await _tap(tester, 'preview_api');
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Cancel').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
