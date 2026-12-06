import 'package:ffmpegpp_gui/pages/ai_settings_mobile.dart';
import 'package:ffmpegpp_gui/pages/settings_page.dart';
import 'package:ffmpegpp_gui/pages/settings_search.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/theme/app_design_tokens.dart';
import 'package:ffmpegpp_gui/theme/app_strings.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/glass_panel.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _MemoryConfigService extends ConfigService {
  @override
  Future<void> save() async {}
}

class _SettingsState extends AppState {
  final _memory = _MemoryConfigService();

  @override
  ConfigService get configService => _memory;
}

Widget _harness(
  AppState state,
  Widget child, {
  double scale = 1,
  Brightness brightness = Brightness.light,
  ThemeData? theme,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: theme ?? ThemeData(brightness: brightness),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
      child: child!,
    ),
    home: Scaffold(body: child),
  ),
);

void _setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

void main() {
  late AppState state;

  setUp(() {
    state = _SettingsState();
    state.config
      ..language = 'en'
      ..cardStyle = 'gray'
      ..menuStyle = 'gray'
      ..pillStyle = 'gray'
      ..navStyle = 'gray'
      ..aiEnabled = true
      ..mcpEnabled = false;
  });
  tearDown(() => state.dispose());

  testWidgets('settings search grows and clear retains a 44-point target', (
    tester,
  ) async {
    _setViewport(tester, const Size(1280, 1000));
    await tester.pumpWidget(_harness(state, const SettingsPage(), scale: 2));
    await tester.pumpAndSettle();

    final search = find.byKey(const ValueKey('settings_search_field'));
    expect(tester.getSize(search).height, greaterThanOrEqualTo(44));
    final field = tester.widget<TextField>(search);
    expect(
      field.decoration!.fillColor,
      AppDesignTokens.input(Brightness.light),
    );
    final nav = tester.widget<GlassPanel>(find.byType(GlassPanel).first);
    expect(nav.surfaceStyle, GlassSurfaceStyle.glass);

    await tester.enterText(search, 'no_matching_setting_12345');
    await tester.pumpAndSettle();
    final clear = find.descendant(
      of: search,
      matching: find.byType(IconButton),
    );
    expect(clear, findsOneWidget);
    expect(tester.getSize(clear).width, greaterThanOrEqualTo(44));
    expect(tester.getSize(clear).height, greaterThanOrEqualTo(44));
    expect(tester.widget<IconButton>(clear).tooltip, 'Clear search');
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop settings search fits production large-text scaling', (
    tester,
  ) async {
    _setViewport(tester, const Size(1280, 1000));
    // Match app.dart: default user font (17/14) multiplied by the system 2x.
    await tester.pumpWidget(
      _harness(
        state,
        const SettingsPage(),
        scale: 17 / 14 * 2,
        theme: AppTheme.light(),
      ),
    );
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('settings_search_field'));
    final editable = find.descendant(
      of: search,
      matching: find.byType(EditableText),
    );
    await tester.enterText(search, 'gypq Search');
    await tester.pumpAndSettle();
    final renderEditable = tester
        .state<EditableTextState>(editable)
        .renderEditable;
    expect(
      renderEditable.size.height,
      greaterThanOrEqualTo(renderEditable.preferredLineHeight),
      reason:
          'The editable line must fit without clipping at the production scale',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('permission toggles wrap at 320 points and 200 percent text', (
    tester,
  ) async {
    _setViewport(tester, const Size(320, 1000));
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        _harness(
          state,
          Consumer<AppState>(
            builder: (context, state, _) =>
                SingleChildScrollView(child: aiSettingsContent(context, state)),
          ),
          scale: 2,
        ),
      );
      await tester.pumpAndSettle();

      final readAccess = find.text('Read Access');
      await tester.ensureVisible(readAccess);
      final row = find
          .ancestor(of: readAccess, matching: find.byType(InkWell))
          .first;
      expect(tester.getSize(row).height, greaterThanOrEqualTo(44));
      final description = tester.widget<Text>(
        find.text('Allow AI to read files and directories'),
      );
      expect(description.maxLines, isNull);
      expect(find.bySemanticsLabel(RegExp('Read Access')), findsOneWidget);
      final before = state.config.aiReadAccess;
      await tester.tap(readAccess);
      await tester.pumpAndSettle();
      expect(state.config.aiReadAccess, !before);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('floating provider search grows without covering list content', (
    tester,
  ) async {
    _setViewport(tester, const Size(320, 900));
    await tester.pumpWidget(
      _harness(state, MobileAiProvidersPage(state: state), scale: 2),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ai_search_collapsed')));
    await tester.pumpAndSettle();

    final search = find.byKey(const ValueKey('ai_provider_search'));
    expect(search, findsOneWidget);
    final pill = find
        .ancestor(of: search, matching: find.byType(MobileGlassPill))
        .first;
    expect(tester.widget<MobileGlassPill>(pill).height, isNull);
    expect(tester.getSize(pill).height, greaterThanOrEqualTo(58));
    final strings = AppStrings.of('en');
    final filter = find.byTooltip(strings.aiFilter);
    expect(tester.getSize(filter).width, greaterThanOrEqualTo(44));
    expect(tester.takeException(), isNull);
  });

  for (final language in ['en', 'zh']) {
    testWidgets(
      'skip-confirmation chips fit at 320 points and 200 percent: $language',
      (tester) async {
        state.config
          ..language = language
          ..aiApproveMode = 'ask';
        _setViewport(tester, const Size(320, 1000));
        await tester.pumpWidget(
          _harness(state, const MobileAiAdvancedPage(), scale: 2),
        );
        await tester.pumpAndSettle();
        final labels = language == 'zh'
            ? ['保存', '撤销/重做', '错误检查', '清空画布', '工具执行']
            : ['Save', 'Undo/Redo', 'Error Check', 'Clear Canvas', 'Run Tools'];
        // Build the entire lazy section before checking its localized labels.
        final chips = find.byKey(const ValueKey('ai_skip_confirmation'));
        final viewport = tester.getRect(find.byType(ListView));
        // Drag in the list gutter: its center can land on the multiline prompt
        // field, whose nested scrollable legitimately consumes that gesture.
        for (var i = 0; i < 60 && chips.evaluate().isEmpty; i++) {
          await tester.dragFrom(
            viewport.topLeft + Offset(12, viewport.height * 0.75),
            const Offset(0, -300),
          );
          await tester.pumpAndSettle();
        }
        expect(chips, findsOneWidget);
        await tester.ensureVisible(chips);
        for (final label in labels) {
          final text = find.descendant(of: chips, matching: find.text(label));
          expect(text, findsOneWidget);
          expect(tester.widget<Text>(text).style?.fontSize, 11);
          final chip = find
              .ancestor(of: text, matching: find.byType(AnimatedContainer))
              .first;
          final size = tester.getSize(chip);
          expect(size.height, greaterThanOrEqualTo(44));
          expect(size.width, lessThan(320));
          expect(
            tester.getSize(text).width + 16,
            lessThanOrEqualTo(size.width + 0.01),
          );
        }
        expect(tester.takeException(), isNull);
      },
    );

    for (final brightness in Brightness.values) {
      testWidgets('API key privacy and reveal target: $language $brightness', (
        tester,
      ) async {
        state.config.language = language;
        _setViewport(tester, const Size(412, 1000));
        var committed = <String>[];
        await tester.pumpWidget(
          _harness(
            state,
            MobileMultiKeyPage(
              keys: const ['sk-test-key'],
              onChanged: (keys) => committed = keys,
            ),
            scale: 2,
            brightness: brightness,
          ),
        );
        await tester.pumpAndSettle();
        final field = find.byType(TextField).first;
        var input = tester.widget<TextField>(field);
        expect(input.obscureText, isTrue);
        expect(input.autocorrect, isFalse);
        expect(input.enableSuggestions, isFalse);
        expect(input.enableIMEPersonalizedLearning, isFalse);
        expect(input.decoration!.fillColor, AppDesignTokens.input(brightness));
        final reveal = find.byTooltip(
          language == 'zh' ? '显示密钥' : 'Show API key',
        );
        expect(tester.getSize(reveal).width, greaterThanOrEqualTo(44));
        expect(tester.getSize(reveal).height, greaterThanOrEqualTo(44));
        await tester.tap(reveal);
        await tester.pumpAndSettle();
        input = tester.widget<TextField>(field);
        expect(input.obscureText, isFalse);
        expect(
          find.byTooltip(language == 'zh' ? '隐藏密钥' : 'Hide API key'),
          findsOneWidget,
        );
        await tester.enterText(field, 'sk-updated-key');
        await tester.pump();
        expect(committed, ['sk-updated-key']);
        expect(tester.takeException(), isNull);
      });
    }
  }

  test(
    'settings search still finds bilingual settings and preserves highlights',
    () {
      final search = SettingsSearch('api 地址');
      expect(
        search.score(
          title: 'API Base URL',
          alternateTitle: 'API 地址',
          keywords: const ['server endpoint'],
          section: 'AI',
          alternateSection: 'AI 设置',
        ),
        greaterThan(0),
      );
      expect(search.highlights('API 地址'), isNotEmpty);
    },
  );
}
