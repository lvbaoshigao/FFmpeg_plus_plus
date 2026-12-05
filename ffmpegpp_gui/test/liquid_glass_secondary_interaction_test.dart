import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/ai_settings_mobile.dart';
import 'package:ffmpegpp_gui/pages/config_library_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/quick_config_storage.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_mobile_nav.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _MemoryConfig extends ConfigService {
  AppConfig _settings = AppConfig()
    ..language = 'en'
    ..useThemeColor = false
    ..cardStyle = 'gray'
    ..pillStyle = 'gray'
    ..navStyle = 'liquid'
    ..selectionIndicatorStyle = 'theme'
    ..mobileNavLiquidGlassEnabled = false
    ..disableAnimations = false;

  int libraryLoads = 0;
  int librarySaves = 0;
  int settingsUpdates = 0;

  @override
  AppConfig get config => _settings;

  @override
  Future<void> update(AppConfig Function(AppConfig) transform) async {
    settingsUpdates++;
    _settings = transform(_settings);
  }

  @override
  Future<List<Map<String, dynamic>>> loadLibrary() async {
    libraryLoads++;
    return [];
  }

  @override
  Future<void> saveLibrary(List<Map<String, dynamic>> entries) async {
    librarySaves++;
  }

  @override
  Future<void> flush() async {}
}

class _SecondaryState extends AppState {
  final storage = _MemoryConfig();

  @override
  ConfigService get configService => storage;
}

Finder get _bar => find.byType(AppLiquidTabBar);

Finder _tab(int index) =>
    find.descendant(of: _bar, matching: find.byKey(ValueKey('app-tab-$index')));

Finder get _selection => find.descendant(
  of: _bar,
  matching: find.byKey(const ValueKey('app-tab-selection')),
);

Finder get _lens =>
    find.descendant(of: _bar, matching: find.byType(RawMagnifier));

Finder get _basic => find.byKey(const ValueKey('ai_provider_config'));
Finder get _models => find.byKey(const ValueKey('ai_provider_models'));

Finder get _nameField =>
    find.descendant(of: _basic, matching: find.byType(TextField)).first;

Future<_SecondaryState> _mount(
  WidgetTester tester, {
  required Widget child,
  bool mobile = true,
  Size size = const Size(390, 844),
  void Function(AppConfig)? configure,
}) async {
  final previousMobile = debugIsMobilePlatformOverride;
  final previousDirectory = QuickConfigStorage.directoryOverride;
  final directory = Directory.systemTemp.createTempSync(
    'secondary-glass-interaction-',
  );
  final state = _SecondaryState();
  configure?.call(state.config);
  debugIsMobilePlatformOverride = mobile;
  QuickConfigStorage.directoryOverride = directory;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = const FakeViewPadding(top: 24, bottom: 34);
  addTearDown(() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    state.dispose();
    debugIsMobilePlatformOverride = previousMobile;
    QuickConfigStorage.directoryOverride = previousDirectory;
    tester.view.reset();
    await tester.runAsync(() => directory.delete(recursive: true));
  });

  // ConfigLibraryPage owns the asynchronous storage read. Wait for that page's
  // actual selector instead of racing it with a second loadAll call.
  await tester.runAsync(() async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.dark(glassEffect: 'none'),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: false,
              highContrast: false,
              textScaler: TextScaler.noScaling,
            ),
            child: child!,
          ),
          home: Scaffold(body: child),
        ),
      ),
    );
    final waiting = Stopwatch()..start();
    while (_bar.evaluate().isEmpty &&
        waiting.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
    }
  });
  await tester.pumpAndSettle();
  expect(_bar, findsOneWidget);
  expect(_selection, findsOneWidget);
  expect(_lens, findsNothing);
  expect(tester.takeException(), isNull);
  return state;
}

Future<void> _holdAndRelease(
  WidgetTester tester, {
  required int from,
  required int to,
  required VoidCallback whileHeld,
  required VoidCallback afterRelease,
}) async {
  expect(tester.widget<AppLiquidTabBar>(_bar).currentIndex, from);
  final originalBar = tester.getRect(_bar);
  final restingSelection = tester.getSize(_selection);
  final gesture = await tester.startGesture(tester.getCenter(_tab(to)));
  try {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(_lens, findsOneWidget);
    final earlyScale = tester.widget<RawMagnifier>(_lens).magnificationScale;
    expect(earlyScale, greaterThan(1));

    await tester.pump(const Duration(milliseconds: 120));
    final heldLens = tester.widget<RawMagnifier>(_lens);
    expect(heldLens.magnificationScale, greaterThan(earlyScale + 0.005));
    expect(heldLens.magnificationScale, lessThanOrEqualTo(1.30));
    expect(
      tester.getSize(_selection).width,
      greaterThan(restingSelection.width),
    );
    expect(
      tester.getSize(_selection).height,
      greaterThan(restingSelection.height),
    );
    expect(tester.getRect(_bar), originalBar);
    expect(tester.widget<AppLiquidTabBar>(_bar).currentIndex, from);
    whileHeld();
  } finally {
    // 160ms exercises pointer pressure without crossing the long-press timeout.
    await gesture.up();
  }
  await tester.pumpAndSettle();
  expect(tester.widget<AppLiquidTabBar>(_bar).currentIndex, to);
  expect(_lens, findsNothing);
  expect(tester.getRect(_bar), originalBar);
  expect(
    tester.getSize(_selection).width,
    closeTo(restingSelection.width, 0.1),
  );
  expect(
    tester.getSize(_selection).height,
    closeTo(restingSelection.height, 0.1),
  );
  afterRelease();
  expect(tester.takeException(), isNull);
}

void main() {
  for (final side in ['left', 'right']) {
    testWidgets(
      'compact config tabs grow on hold and switch content on release, $side handed',
      (tester) async {
        final state = await _mount(
          tester,
          child: const ConfigLibraryPage(),
          configure: (config) => config.mobileBottomActionSide = side,
        );
        final pageElement = tester.element(find.byType(ConfigLibraryPage));
        final rect = tester.getRect(_bar);
        final style = tester.widget<AppLiquidTabBar>(_bar).style;
        expect(rect.width, 152);
        expect(style.capsuleHeight, 44);
        expect(style.capsuleInset, 3);
        expect(style.iconSize, 18);
        expect(style.horizontalMargin, 0);
        expect(style.bottomGap, 0);
        final margin = kAppLiquidTabBarStyle.horizontalMargin;
        if (side == 'left') {
          expect(rect.left, closeTo(margin, 0.1));
        } else {
          expect(rect.right, closeTo(390 - margin, 0.1));
        }
        expect(find.text('Nodes'), findsOneWidget);
        expect(find.text('Quick'), findsOneWidget);
        expect(find.text('No configs yet'), findsOneWidget);

        await _holdAndRelease(
          tester,
          from: 0,
          to: 1,
          whileHeld: () {
            expect(find.text('No configs yet'), findsOneWidget);
            expect(find.text('No quick configs yet'), findsNothing);
          },
          afterRelease: () {
            expect(find.text('No quick configs yet'), findsOneWidget);
            expect(find.text('No configs yet'), findsNothing);
          },
        );
        await _holdAndRelease(
          tester,
          from: 1,
          to: 0,
          whileHeld: () =>
              expect(find.text('No quick configs yet'), findsOneWidget),
          afterRelease: () =>
              expect(find.text('No configs yet'), findsOneWidget),
        );
        expect(
          tester.element(find.byType(ConfigLibraryPage)),
          same(pageElement),
        );
        expect(state.storage.libraryLoads, 1);
        expect(state.storage.librarySaves, 0);
        expect(state.storage.settingsUpdates, 0);
      },
    );
  }

  testWidgets(
    'new provider tabs preserve an unsaved draft through press release',
    (tester) async {
      final state = await _mount(
        tester,
        child: const MobileAiProviderDetailPage(),
      );
      final pageElement = tester.element(
        find.byType(MobileAiProviderDetailPage),
      );
      await tester.ensureVisible(_nameField);
      await tester.enterText(_nameField, 'Unsaved local provider');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _holdAndRelease(
        tester,
        from: 0,
        to: 1,
        whileHeld: () => expect(_basic, findsOneWidget),
        afterRelease: () {
          expect(_models, findsOneWidget);
          expect(_basic, findsNothing);
          expect(
            find
                .byKey(const ValueKey('provider_models_fetch_round'))
                .hitTestable(),
            findsOneWidget,
          );
          expect(
            find
                .byKey(const ValueKey('provider_models_add_round'))
                .hitTestable(),
            findsOneWidget,
          );
        },
      );
      await _holdAndRelease(
        tester,
        from: 1,
        to: 0,
        whileHeld: () => expect(_models, findsOneWidget),
        afterRelease: () {
          expect(_basic, findsOneWidget);
          expect(_models, findsNothing);
          expect(
            tester.widget<TextField>(_nameField).controller!.text,
            'Unsaved local provider',
          );
          expect(
            find
                .byKey(const ValueKey('provider_models_add_round'))
                .hitTestable(),
            findsNothing,
          );
        },
      );
      expect(
        tester.element(find.byType(MobileAiProviderDetailPage)),
        same(pageElement),
      );
      expect(state.config.aiProfiles, isEmpty);
      expect(state.storage.settingsUpdates, 0);
    },
  );

  testWidgets(
    'narrow desktop provider starts on Models and preserves its local draft',
    (tester) async {
      final profile = AiProfile(id: 'saved-provider', name: 'Saved provider')
        ..models.add(
          AiModelEntry(id: 'local-model', displayName: 'Local model'),
        );
      final state = await _mount(
        tester,
        mobile: false,
        size: const Size(600, 844),
        child: MobileAiProviderDetailPage(profileId: profile.id, initialTab: 1),
        configure: (config) => config.aiProfiles = [profile],
      );
      expect(
        find.byKey(const ValueKey('provider_desktop_sidebar')),
        findsNothing,
      );
      expect(tester.widget<AppLiquidTabBar>(_bar).currentIndex, 1);
      expect(
        find.byKey(const ValueKey('model_row_local-model')),
        findsOneWidget,
      );
      expect(find.text('Local model'), findsOneWidget);
      await _holdAndRelease(
        tester,
        from: 1,
        to: 0,
        whileHeld: () => expect(_models, findsOneWidget),
        afterRelease: () => expect(_basic, findsOneWidget),
      );
      await tester.ensureVisible(_nameField);
      await tester.enterText(_nameField, 'Desktop draft');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _holdAndRelease(
        tester,
        from: 0,
        to: 1,
        whileHeld: () => expect(_basic, findsOneWidget),
        afterRelease: () {
          expect(_models, findsOneWidget);
          expect(
            find.byKey(const ValueKey('model_row_local-model')),
            findsOneWidget,
          );
          expect(
            find
                .byKey(const ValueKey('provider_models_clear_round'))
                .hitTestable(),
            findsOneWidget,
          );
        },
      );
      await _holdAndRelease(
        tester,
        from: 1,
        to: 0,
        whileHeld: () => expect(_models, findsOneWidget),
        afterRelease: () => expect(
          tester.widget<TextField>(_nameField).controller!.text,
          'Desktop draft',
        ),
      );
      expect(state.config.aiProfiles.single, same(profile));
      expect(profile.name, 'Saved provider');
      expect(profile.models.single.id, 'local-model');
      expect(state.storage.settingsUpdates, 0);
    },
  );
}
