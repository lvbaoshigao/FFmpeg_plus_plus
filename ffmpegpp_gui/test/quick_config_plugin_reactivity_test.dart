import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/quick_config_page.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/plugins/plugin_node_catalog.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/audio_volume_step_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'plugin_node_test.dart' as fixture;

// The production AppState forwards manager notifications. Isolate the wizard's
// subscription here so no native backend or plugin execution is needed.
class _State extends AppState {
  _State() {
    config
      ..pluginsEnabled = true
      ..language = 'en';
  }

  void publishPlugins(Iterable<PluginManifest> plugins) {
    PluginNodeCatalog.instance.replaceAll(plugins);
    notifyListeners();
  }

  void setPluginsEnabled(bool enabled) {
    config.pluginsEnabled = enabled;
    notifyListeners();
  }

  void setLanguage(String language) {
    config.language = language;
    notifyListeners();
  }
}

const _pluginPicker = ValueKey('quick_pick_plugin_org.ffmpegpp.volume/volume');

Future<void> _open(
  WidgetTester tester,
  _State state, {
  QuickConfig? config,
  Future<void> Function(QuickConfig)? onSave,
  bool? isZh,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1200, 900);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<QuickConfig>(
                context: context,
                builder: (_) => QuickConfigPage(
                  config:
                      config ??
                      QuickConfig(
                        id: 'reactive-draft',
                        fileType: QuickFileType.audio,
                        nodes: [],
                      ),
                  isZh: isZh,
                  onSave: onSave ?? (_) async {},
                ),
              ),
              child: const Text('Open wizard'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open wizard'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => PluginNodeCatalog.instance.clear());
  tearDown(() => PluginNodeCatalog.instance.clear());

  testWidgets('open wizard receives a catalog that arrives after startup', (
    tester,
  ) async {
    final state = _State();
    addTearDown(state.dispose);
    await _open(tester, state);
    final draft = tester.state(find.byType(QuickConfigPage));
    expect(find.byKey(_pluginPicker), findsNothing);

    state.publishPlugins([fixture.fixture()]);
    await tester.pumpAndSettle();

    expect(find.byKey(_pluginPicker), findsOneWidget);
    expect(tester.state(find.byType(QuickConfigPage)), same(draft));
  });

  testWidgets('catalog availability changes refresh existing candidates', (
    tester,
  ) async {
    final state = _State();
    addTearDown(state.dispose);
    final manifest = fixture.fixture();
    state.publishPlugins([manifest]);
    await _open(tester, state);
    expect(find.byKey(_pluginPicker), findsOneWidget);

    state.publishPlugins([]);
    await tester.pumpAndSettle();
    expect(find.byKey(_pluginPicker), findsNothing);

    state.publishPlugins([manifest]);
    await tester.pumpAndSettle();
    expect(find.byKey(_pluginPicker), findsOneWidget);
  });

  testWidgets('global plugin switch refreshes without a catalog revision', (
    tester,
  ) async {
    final state = _State();
    addTearDown(state.dispose);
    state.publishPlugins([fixture.fixture()]);
    await _open(tester, state);
    final revision = PluginNodeCatalog.instance.revision;
    expect(find.byKey(_pluginPicker), findsOneWidget);

    state.setPluginsEnabled(false);
    await tester.pumpAndSettle();
    expect(find.byKey(_pluginPicker), findsNothing);
    expect(PluginNodeCatalog.instance.revision, revision);

    state.setPluginsEnabled(true);
    await tester.pumpAndSettle();
    expect(find.byKey(_pluginPicker), findsOneWidget);
  });

  testWidgets(
    'plugin refresh preserves unsaved nodes, parameters and edit step',
    (tester) async {
      final state = _State();
      addTearDown(state.dispose);
      final original = QuickConfig(
        id: 'reactive-draft',
        fileType: QuickFileType.audio,
        nodes: [],
      );
      QuickConfig? saved;
      await _open(
        tester,
        state,
        config: original,
        onSave: (value) async => saved = value,
      );
      await _tap(tester, const ValueKey('quick_pick_audioVolume'));
      await _tap(tester, const ValueKey('quick_next'));
      await tester.tap(find.widgetWithText(ChoiceChip, '+5 dB'));
      await tester.pumpAndSettle();
      final draft = tester.state(find.byType(QuickConfigPage));
      final editor = tester.state(find.byType(AudioVolumeStepEditor));
      final params = tester
          .widget<AudioVolumeStepEditor>(find.byType(AudioVolumeStepEditor))
          .params;
      expect(params['volume_db'], 5.0);

      state.publishPlugins([fixture.fixture()]);
      await tester.pumpAndSettle();
      state.setPluginsEnabled(false);
      await tester.pumpAndSettle();
      state.setPluginsEnabled(true);
      await tester.pumpAndSettle();

      expect(tester.state(find.byType(QuickConfigPage)), same(draft));
      expect(tester.state(find.byType(AudioVolumeStepEditor)), same(editor));
      expect(find.byKey(const ValueKey('quick_add_node')), findsOneWidget);
      expect(
        tester
            .widget<AudioVolumeStepEditor>(find.byType(AudioVolumeStepEditor))
            .params['volume_db'],
        5.0,
      );
      expect(original.nodes, isEmpty);

      await _tap(tester, const ValueKey('quick_save'));
      expect(saved!.nodes, hasLength(1));
      expect(saved!.nodes!.single.type, PipelineStepType.audioVolume);
      expect(saved!.nodes!.single.params['volume_db'], 5.0);
      expect(original.nodes, isEmpty);
    },
  );

  for (final overrideLanguage in [false, true]) {
    testWidgets(
      'language refresh ${overrideLanguage ? 'respects an explicit override' : 'follows AppState'}',
      (tester) async {
        final state = _State();
        addTearDown(state.dispose);
        await _open(tester, state, isZh: overrideLanguage ? false : null);
        expect(find.text('Quick configuration'), findsOneWidget);

        state.setLanguage('zh');
        await tester.pumpAndSettle();

        expect(
          find.text(overrideLanguage ? 'Quick configuration' : '快捷配置向导'),
          findsOneWidget,
        );
      },
    );
  }
}
