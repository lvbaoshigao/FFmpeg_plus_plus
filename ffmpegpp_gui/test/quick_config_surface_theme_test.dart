import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/quick_config_page.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/quick_config_pipeline.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_alert_dialog.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/audio_volume_step_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Future<ThemeData> _open(
  WidgetTester tester, {
  Brightness brightness = Brightness.dark,
  String effect = 'liquid',
  bool highContrast = false,
  bool reducedMotion = false,
  bool reducedTransparency = false,
  bool solid = false,
  bool followTheme = false,
  Size size = const Size(1200, 900),
  double textScale = 1,
  double keyboardInset = 0,
  List<PipelineNode> nodes = const [],
  Future<void> Function(QuickConfig)? onSave,
  Future<void> Function(QuickConfig, PipelineGraph)? onExecute,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final state = AppState();
  state.config
    ..language = 'en'
    ..glassEffect = effect
    ..cardOpacity = 1
    ..glassClarity = 0.45
    ..settingsGlassMode = solid ? 'solid' : 'follow'
    ..useThemeColor = followTheme
    ..glassFollowTheme = followTheme;
  addTearDown(state.dispose);
  final theme = brightness == Brightness.dark
      ? AppTheme.dark(glassEffect: effect, useThemeColor: followTheme)
      : AppTheme.light(glassEffect: effect, useThemeColor: followTheme);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            highContrast: highContrast,
            disableAnimations: reducedMotion,
            textScaler: TextScaler.linear(textScale),
            viewInsets: EdgeInsets.only(bottom: keyboardInset),
          ),
          child: glass.GlassAccessibilityScope(
            reduceTransparency: reducedTransparency,
            child: child!,
          ),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<QuickConfig>(
                context: context,
                // Surface contrast must not depend on the route's dim barrier.
                barrierColor: Colors.transparent,
                animationStyle: reducedMotion
                    ? AnimationStyle.noAnimation
                    : null,
                builder: (_) => QuickConfigPage(
                  config: QuickConfig(
                    id: 'surface-test',
                    name: 'A long saved configuration name',
                    fileType: QuickFileType.audio,
                    nodes: nodes,
                  ),
                  isZh: false,
                  onSave: onSave ?? (_) async {},
                  onExecute: onExecute,
                ),
              ),
              child: const Text('Open quick configuration'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open quick configuration'));
  await tester.pumpAndSettle();
  return theme;
}

BoxDecoration _surface(WidgetTester tester) =>
    tester
            .widget<DecoratedBox>(
              find.byKey(const ValueKey('quick_dialog_surface')),
            )
            .decoration
        as BoxDecoration;

Future<void> _tap(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

double _contrast(Color foreground, Color background) {
  final first = foreground.computeLuminance();
  final second = background.computeLuminance();
  return first > second
      ? (first + 0.05) / (second + 0.05)
      : (second + 0.05) / (first + 0.05);
}

void main() {
  for (final brightness in Brightness.values) {
    for (final effect in ['liquid', 'blur']) {
      testWidgets('$brightness $effect keeps dense dialog content opaque', (
        tester,
      ) async {
        final theme = await _open(
          tester,
          brightness: brightness,
          effect: effect,
        );
        expect(find.byType(AppModalSurface), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
        final fill = _surface(tester).color!;
        expect(fill.a, 1);
        expect(fill, theme.dialogTheme.backgroundColor);
        for (final backdrop in [Colors.white, Colors.black]) {
          expect(
            _contrast(
              theme.colorScheme.onSurfaceVariant,
              Color.alphaBlend(fill, backdrop),
            ),
            greaterThanOrEqualTo(4.5),
          );
        }
        final dialogMaterial = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(Dialog),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(dialogMaterial.color, Colors.transparent);
        // Restore the normal dialog theme within the editor subtree.
        final editorTheme = Theme.of(
          tester.element(find.byKey(const ValueKey('quick_pick_audioVolume'))),
        );
        expect(
          editorTheme.dialogTheme.backgroundColor,
          theme.dialogTheme.backgroundColor,
        );
        expect(
          glass.InheritedGlassSurfaceStyle.maybeOf(
            tester.element(
              find.byKey(const ValueKey('quick_pick_audioVolume')),
            ),
          ),
          glass.GlassSurfaceStyle.solid,
        );
        final add = tester.widget<OutlinedButton>(
          find.byKey(const ValueKey('quick_pick_audioVolume')),
        );
        expect(add.style!.backgroundColor!.resolve({})!.a, lessThan(0.1));
        expect(find.text('Available nodes'), findsOneWidget);
        expect(find.text('1 · Select nodes'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('$brightness respects reduce transparency on its own', (
      tester,
    ) async {
      await _open(tester, brightness: brightness, reducedTransparency: true);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(_surface(tester).color!.a, 1);
      expect(tester.takeException(), isNull);
    });

    for (final highContrast in [false, true]) {
      testWidgets(
        '$brightness accessible content skips live filtering ($highContrast)',
        (tester) async {
          await _open(
            tester,
            brightness: brightness,
            highContrast: highContrast,
            reducedMotion: !highContrast,
          );
          expect(find.byType(BackdropFilter), findsNothing);
          expect(_surface(tester).color!.a, 1);
          expect(find.byKey(const ValueKey('quick_close')), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final effect in ['none', 'theme', 'gray']) {
    testWidgets('$effect uses a solid surface without backdrop work', (
      tester,
    ) async {
      await _open(tester, effect: effect);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(_surface(tester).color!.a, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the glass opt-out stays solid', (tester) async {
    await _open(tester, solid: true);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(_surface(tester).color!.a, 1);
  });

  testWidgets('theme-following configuration keeps opaque readable content', (
    tester,
  ) async {
    final theme = await _open(tester, followTheme: true);
    final fill = _surface(tester).color!;
    expect(fill, theme.dialogTheme.backgroundColor);
    expect(fill.a, 1);
    expect(
      _contrast(
        theme.colorScheme.onSurface,
        Color.alphaBlend(fill, Colors.white),
      ),
      greaterThanOrEqualTo(4.5),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow enlarged text and keyboard keep the flow reachable', (
    tester,
  ) async {
    await _open(
      tester,
      size: const Size(320, 640),
      textScale: 1.5,
      keyboardInset: 180,
    );
    expect(find.byKey(const ValueKey('quick_compact_scroll')), findsOneWidget);
    await _tap(tester, const ValueKey('quick_pick_audioVolume'));
    expect(find.text('Sequence (1)'), findsOneWidget);
    await _tap(tester, const ValueKey('quick_next'));
    expect(find.byType(AudioVolumeStepEditor), findsOneWidget);
    await _tap(tester, const ValueKey('quick_add_node'));
    expect(find.byKey(const ValueKey('quick_catalog')), findsOneWidget);
    await _tap(tester, const ValueKey('quick_save'));
    expect(find.byType(QuickConfigPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'sequence controls and editor navigation retain save and queue order',
    (tester) async {
      final first = createQuickConfigNode(
        PipelineStepType.audioVolume,
        MediaType.audio,
      );
      final second = createQuickConfigNode(
        PipelineStepType.audioVolume,
        MediaType.audio,
      );
      final events = <String>[];
      await _open(
        tester,
        nodes: [first, second],
        onSave: (config) async {
          events.add('save');
          expect(config.nodes!.single.id, second.id);
        },
        onExecute: (config, graph) async {
          events.add('queue');
          expect(graph.nodes[1].id, second.id);
        },
      );
      await _tap(tester, ValueKey('quick_up_${second.id}'));
      final rows = tester.widgetList<ListTile>(find.byType(ListTile));
      expect(rows.first.key, ValueKey('quick_node_${second.id}'));
      await _tap(tester, ValueKey('quick_node_${second.id}'));
      await tester.tap(find.byTooltip('Next node'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('quick_editor_${first.id}')), findsOneWidget);
      await tester.tap(find.byTooltip('Previous node'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('quick_editor_${second.id}')), findsOneWidget);
      await _tap(tester, const ValueKey('quick_add_node'));
      await _tap(tester, ValueKey('quick_remove_${first.id}'));
      await _tap(tester, const ValueKey('quick_execute'));
      expect(events, ['save', 'queue']);
      expect(find.byType(QuickConfigPage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'save failures use a bounded notice while keeping settings reachable',
    (tester) async {
      final node = createQuickConfigNode(
        PipelineStepType.audioVolume,
        MediaType.audio,
      );
      // A storage failure exercises the same bounded notice as chain validation.
      await _open(
        tester,
        nodes: [node],
        onSave: (_) async => throw StateError('storage unavailable'),
      );
      await _tap(tester, const ValueKey('quick_save'));
      expect(find.byKey(const ValueKey('quick_warning')), findsOneWidget);
      expect(find.textContaining('Could not save:'), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const ValueKey('quick_next')))
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
