import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/ai_settings_mobile.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _SettingsState extends AppState {
  final fixture = AppConfig()
    ..language = 'en'
    ..cardStyle = 'gray'
    ..pillStyle = 'gray'
    ..navStyle = 'gray'
    ..menuStyle = 'gray'
    ..dropdownAppearance = 'gray';

  @override
  AppConfig get config => fixture;

  @override
  Future<void> updateConfig(AppConfig Function(AppConfig) transform) async {
    transform(fixture);
    notifyListeners();
  }

  @override
  Future<void> updateConfigAndFlush(AppConfig Function(AppConfig) transform) =>
      updateConfig(transform);
}

Future<void> _pump(
  WidgetTester tester,
  _SettingsState state, {
  required Size size,
  double textScale = 1,
  TextDirection direction = TextDirection.ltr,
  Widget? child,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: true,
          ),
          child: Directionality(textDirection: direction, child: child!),
        ),
        home:
            child ??
            const MobileAiProviderDetailPage(
              profileId: 'provider',
              initialTab: 1,
            ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

_SettingsState _state({int models = 20}) {
  final state = _SettingsState();
  state.fixture.aiProfiles = [
    AiProfile(
      id: 'provider',
      name: 'A provider with a long display name',
      apiUrl: 'https://example.com/v1',
      model: models == 0 ? '' : 'model-0',
      models: List.generate(
        models,
        (i) => AiModelEntry(
          id: 'model-$i',
          displayName: 'Model $i with an extended descriptive label',
        ),
      ),
    ),
  ];
  state.fixture.activeAiProfileId = 'provider';
  return state;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    debugIsMobilePlatformOverride = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), (
          call,
        ) async {
          if (call.method == 'isMaximized') return false;
          return null;
        });
  });

  tearDown(() {
    debugIsMobilePlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
  });

  for (final sample in [
    (const Size(320, 740), 1.0, TextDirection.ltr),
    (const Size(320, 740), 2.0, TextDirection.rtl),
    (const Size(390, 844), 2.0, TextDirection.rtl),
    (const Size(900, 700), 1.0, TextDirection.ltr),
  ]) {
    testWidgets(
      'Model search and actions share a dock at ${sample.$1}, scale ${sample.$2}, ${sample.$3}',
      (tester) async {
        debugIsMobilePlatformOverride = sample.$1.width < 700;
        final state = _state();
        await _pump(
          tester,
          state,
          size: sample.$1,
          textScale: sample.$2,
          direction: sample.$3,
        );
        final search = find.byKey(
          const ValueKey('provider_model_search_field'),
        );
        expect(search, findsOneWidget);
        final searchRect = tester.getRect(search);
        final dock = tester.getRect(
          find.byKey(const ValueKey('provider_models_dock')),
        );
        final compact = find
            .byKey(const ValueKey('provider_models_more'))
            .evaluate()
            .isNotEmpty;
        for (final key in [
          if (compact)
            'provider_models_more'
          else
            'provider_models_fetch_round',
          'provider_models_add_round',
          if (!compact) 'provider_models_clear_round',
        ]) {
          final actionRect = tester.getRect(find.byKey(ValueKey(key)));
          expect(actionRect.center.dy, closeTo(searchRect.center.dy, 2));
          expect(actionRect.width, greaterThanOrEqualTo(44));
          expect(actionRect.height, greaterThanOrEqualTo(44));
          expect(dock.contains(actionRect.center), isTrue);
        }
        expect(searchRect.width, greaterThan(compact ? 148 : 96));
        final list = find.byKey(const ValueKey('ai_provider_models'));
        expect(tester.getRect(list).bottom, lessThanOrEqualTo(dock.top));
        await tester.drag(list, const Offset(0, -2000));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byKey(const ValueKey('provider_models_dock'))),
          dock,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Model search recovers from no results without changing the saved provider',
    (tester) async {
      final state = _state(models: 3);
      await _pump(tester, state, size: const Size(390, 844));
      final search = find.byKey(const ValueKey('provider_model_search_field'));
      await tester.enterText(search, 'no-such-model');
      await tester.pump();
      expect(
        find.byKey(const ValueKey('provider_models_no_results')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('provider_models_no_results')),
        findsNothing,
      );
      expect(state.fixture.aiProfiles.single.models, hasLength(3));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Empty model list retains search and add actions', (
    tester,
  ) async {
    await _pump(tester, _state(models: 0), size: const Size(320, 740));
    expect(
      find.byKey(const ValueKey('provider_model_search_field')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('provider_models_add_round')),
      findsOneWidget,
    );
    expect(find.textContaining('No models yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Compact model menu keeps fetching and confirmed clearing reachable',
    (tester) async {
      final state = _state(models: 3);
      await _pump(
        tester,
        state,
        size: const Size(320, 740),
        textScale: 2,
        direction: TextDirection.rtl,
      );
      await tester.tap(find.byKey(const ValueKey('provider_models_more')));
      await tester.pumpAndSettle();
      expect(find.text('Fetch models'), findsOneWidget);
      await tester.tap(find.text('Clear models'));
      await tester.pumpAndSettle();
      expect(find.text('Clear all models?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No models yet'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('provider_models_more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear models'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No models yet'), findsOneWidget);
      expect(state.fixture.aiProfiles.single.models, hasLength(3));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AI options share a group and MCP connection fields disclose without losing values',
    (tester) async {
      final state = _state();
      state.fixture.mcpEnabled = true;
      state.fixture.mcpPort = 4231;
      state.mcpError = 'The address is already in use. Choose another port and apply the connection settings.';
      await _pump(
        tester,
        state,
        size: const Size(320, 900),
        textScale: 2,
        direction: TextDirection.rtl,
        child: Scaffold(
          body: SingleChildScrollView(
            child: Builder(
              builder: (context) => aiSettingsContent(context, state),
            ),
          ),
        ),
      );
      final serviceCard = tester.widget(
        find
            .ancestor(
              of: find.text('Enable AI assistant'),
              matching: find.byType(AppCard),
            )
            .first,
      );
      final providerCard = tester.widget(
        find
            .ancestor(
              of: find.text('Providers'),
              matching: find.byType(AppCard),
            )
            .first,
      );
      expect(providerCard, same(serviceCard));
      expect(find.text('Port'), findsNothing);
      final disclosure = find.byKey(const ValueKey('mcp_connection_advanced'));
      await tester.ensureVisible(disclosure);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connection and authentication'));
      await tester.pumpAndSettle();
      expect(find.text('Port'), findsOneWidget);
      final port = find.widgetWithText(TextField, '4231');
      expect(port, findsOneWidget);
      await tester.enterText(port, '4232');
      await tester.pump();
      expect(state.fixture.mcpPort, 4232);
      await tester.ensureVisible(disclosure);
      await tester.tap(find.text('Connection and authentication'));
      await tester.pumpAndSettle();
      expect(find.text('Port'), findsNothing);
      await tester.tap(find.text('Connection and authentication'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '4232'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
