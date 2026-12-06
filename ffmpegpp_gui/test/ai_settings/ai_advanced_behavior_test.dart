import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/ai_settings_mobile.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/model_editor_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

AppState _state() {
  final state = AppState();
  state.config
    ..language = 'en'
    ..cardStyle = 'gray'
    ..pillStyle = 'gray'
    ..navStyle = 'gray'
    ..disableAnimations = true;
  return state;
}

Widget _harness(AppState state, Widget child) =>
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(theme: AppTheme.dark(), home: child),
    );

Finder _field(String key) => find.descendant(
  of: find.byKey(ValueKey(key)),
  matching: find.byType(TextField),
);

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 3));
}

void main() {
  for (final enabled in [false, true]) {
    testWidgets(
      'Responses setting documents engine limitation and preserves old draft $enabled',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final state = _state();
        addTearDown(state.dispose);
        final profile = AiProfile(
          id: 'protocol',
          apiUrl: 'https://custom.example/v1/responses?version=7',
          useResponsesApi: enabled,
        );
        state.config.aiProfiles = [profile];
        await tester.pumpWidget(
          _harness(
            state,
            const MobileAiProviderDetailPage(profileId: 'protocol'),
          ),
        );
        await tester.pumpAndSettle();
        // The label's inner Row is separate from the trailing switch. Locate
        // their shared accessible setting instead of depending on that layout.
        final row = find
            .ancestor(
              of: find.text('Responses API'),
              matching: find.byType(MergeSemantics),
            )
            .first;
        final toggle = find.descendant(of: row, matching: find.byType(Switch));
        expect(toggle, findsOneWidget);
        expect(
          find.textContaining('current chat engine does not support Responses'),
          findsOneWidget,
        );
        final control = tester.widget<Switch>(toggle);
        expect(control.value, enabled);
        if (enabled) {
          expect(control.onChanged, isNotNull);
          await tester.ensureVisible(row);
          await tester.tap(find.text('Responses API'));
          await tester.pump();
          expect(tester.widget<Switch>(toggle).value, isFalse);
          expect(tester.widget<Switch>(toggle).onChanged, isNull);
          // Editing this draft has not changed the saved provider.
          expect(profile.useResponsesApi, isTrue);
          expect(
            profile.apiUrl,
            'https://custom.example/v1/responses?version=7',
          );
        } else {
          expect(control.onChanged, isNull);
        }
        expect(tester.takeException(), isNull);
        await _finish(tester);
      },
    );
  }

  testWidgets('advanced model shortcut opens active provider model settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _state();
    addTearDown(state.dispose);
    final profile = AiProfile(
      id: 'active',
      name: 'Draft-safe provider',
      model: 'model-a',
      models: [AiModelEntry(id: 'model-a')],
    );
    state.config
      ..aiProfiles = [profile]
      ..activeAiProfileId = profile.id;
    await tester.pumpWidget(_harness(state, const MobileAiAdvancedPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Models and parameters'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ai_provider_models')), findsOneWidget);
    expect(state.config.aiProfiles.single.model, 'model-a');
    expect(tester.takeException(), isNull);
    await _finish(tester);
  });

  for (final width in [320.0, 1280.0]) {
    testWidgets(
      'title validation and built-in prompt preview preserve custom prompt at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final state = _state();
        addTearDown(state.dispose);
        state.config
          ..aiAutoTitle = true
          ..aiTitlePrompt = 'Keep my title instructions'
          ..aiSystemPrompt = 'My custom prompt with precise whitespace.  ';
        await tester.pumpWidget(_harness(state, const MobileAiAdvancedPage()));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('ai_title_prompt')),
          240,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.enterText(_field('ai_title_prompt'), '   ');
        await tester.pump();
        expect(find.text('Title prompt cannot be empty'), findsOneWidget);
        expect(state.config.aiTitlePrompt, 'Keep my title instructions');
        await tester.enterText(
          _field('ai_title_prompt'),
          'Use short descriptive titles',
        );
        await tester.pump();
        expect(state.config.aiTitlePrompt, 'Use short descriptive titles');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('ai_builtin_prompt_preview')),
          240,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('ai_builtin_prompt_preview')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('ai_builtin_prompt_preview')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Built-in system prompt (read only)'), findsOneWidget);
        expect(find.byType(SelectableText), findsOneWidget);
        expect(
          state.config.aiSystemPrompt,
          'My custom prompt with precise whitespace.  ',
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(
          state.config.aiSystemPrompt,
          'My custom prompt with precise whitespace.  ',
        );
        await _finish(tester);
      },
    );
  }

  for (final width in [412.0, 1280.0]) {
    testWidgets(
      'searching models edits and saves only the matching model at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 915);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final state = _state();
        addTearDown(state.dispose);
        final first = AiModelEntry(
          id: 'first-model',
          displayName: 'First model',
          contextWindow: 16000,
          maxTokens: 2000,
        );
        final target = AiModelEntry(
          id: 'target-model',
          displayName: 'Target model',
          contextWindow: 32000,
          maxTokens: 4000,
        );
        final profile = AiProfile(
          id: 'filtered-models',
          name: 'Filtered models provider',
          apiUrl: 'https://custom.example/v1',
          model: target.id,
          models: [first, target],
        );
        final original = profile.toJson();
        state.config.aiProfiles = [profile];
        await tester.pumpWidget(
          _harness(
            state,
            Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => MobileAiProviderDetailPage(
                        profileId: profile.id,
                        initialTab: 1,
                      ),
                    ),
                  ),
                  child: const Text('Open provider'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open provider'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('provider_model_search')));
        await tester.pumpAndSettle();
        final search = find.byKey(
          const ValueKey('provider_model_search_field'),
        );
        await tester.enterText(search, 'target-model');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('model_row_first-model')),
          findsNothing,
        );
        await tester.tap(find.byKey(const ValueKey('model_row_target-model')));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(_field('model_sheet_id')).controller!.text,
          'target-model',
        );
        expect(
          tester
              .widget<TextField>(_field('model_sheet_context'))
              .controller!
              .text,
          '32000',
        );
        await tester.enterText(_field('model_sheet_id'), 'renamed-model');
        await tester.enterText(
          _field('model_sheet_display_name'),
          'Edited target',
        );
        await tester.tap(find.byKey(const ValueKey('model_sheet_done')));
        await tester.pumpAndSettle();
        expect(profile.toJson(), original);
        await tester.enterText(search, '');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('model_row_first-model')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('model_row_target-model')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('model_row_renamed-model')),
          findsOneWidget,
        );
        // The compact shared action owns a material_ui Tooltip with its own
        // explicit semantic label; the SDK Tooltip finder cannot match it.
        final save = width < 600
            ? find
                  .byWidgetPredicate(
                    (widget) => widget is Tooltip && widget.message == 'Save',
                  )
                  .hitTestable()
            : find.widgetWithText(FilledButton, 'Save').hitTestable();
        expect(save, findsOneWidget);
        await tester.tap(save);
        await tester.pumpAndSettle();
        final saved = state.config.aiProfiles.single;
        expect(saved.id, profile.id);
        expect(saved.models.first.toJson(), first.toJson());
        expect(saved.models.map((model) => model.id), [
          'first-model',
          'renamed-model',
        ]);
        expect(saved.models.last.displayName, 'Edited target');
        expect(saved.models.last.contextWindow, 32000);
        expect(saved.models.last.maxTokens, 4000);
        expect(saved.model, 'renamed-model');
        expect(tester.takeException(), isNull);
        await _finish(tester);
      },
    );
  }

  testWidgets(
    'invalid model token overrides stay editable and cannot silently inherit',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = _state();
      addTearDown(state.dispose);
      final original = AiModelEntry(
        id: 'model-a',
        contextWindow: 16000,
        maxTokens: 2000,
      );
      AiModelEntry? saved;
      await tester.pumpWidget(
        _harness(
          state,
          Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    saved = await showModalBottomSheet<AiModelEntry>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => ModelEditorSheet(
                        entry: original,
                        isNew: false,
                        defaultContextWindow: 16000,
                        defaultMaxTokens: 2000,
                        defaultTemperature: 0.3,
                        isZh: false,
                        cardStyle: 'gray',
                        pillStyle: 'gray',
                      ),
                    );
                  },
                  child: const Text('Open editor'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open editor'));
      await tester.pumpAndSettle();
      final contextField = _field('model_sheet_context');
      final outputField = _field('model_sheet_max_tokens');
      await tester.ensureVisible(contextField);
      await tester.enterText(contextField, 'bad');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('model_sheet_done')));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a positive whole number, or leave empty to inherit'),
        findsOneWidget,
      );
      expect(saved, isNull);
      expect(original.contextWindow, 16000);
      await tester.enterText(contextField, '1000');
      await tester.enterText(outputField, '');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('model_sheet_done')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Max output must be smaller'), findsOneWidget);
      expect(saved, isNull);
      await tester.enterText(contextField, '8000');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('model_sheet_done')));
      await tester.pumpAndSettle();
      expect(saved?.contextWindow, 8000);
      expect(saved?.maxTokens, isNull);
      expect(original.maxTokens, 2000);
      expect(tester.takeException(), isNull);
      await _finish(tester);
    },
  );
}
