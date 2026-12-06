import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/ai_settings_mobile.dart';
import 'package:ffmpegpp_gui/pages/config_library_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/quick_config_storage.dart';
import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_mobile_nav.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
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

Finder _tab(int index) {
  final item = (_bar.evaluate().single.widget as AppLiquidTabBar).items[index];
  return find.descendant(
    of: _bar,
    matching: find.bySemanticsLabel(item.semanticLabel ?? item.label!),
  );
}

Finder get _libraryBar => find.descendant(
  of: _bar,
  matching: find.byKey(const ValueKey('app-library-glass-tab-bar')),
);

Finder get _indicator => find.descendant(
  of: _libraryBar,
  matching: find.byWidgetPredicate(
    (widget) => widget is glass.AnimatedGlassIndicator && widget.paintGlass,
  ),
);

Rect _paintedTabRect(WidgetTester tester, int index) {
  final box = tester.renderObject<RenderBox>(_tab(index));
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

void _expectSelected(WidgetTester tester, int index) {
  final count = tester.widget<AppLiquidTabBar>(_bar).items.length;
  for (var tab = 0; tab < count; tab++) {
    expect(_tab(tab), findsOneWidget);
    expect(
      tester
          .getSemantics(_tab(tab))
          .getSemanticsData()
          .flagsCollection
          .isSelected,
      tab == index ? Tristate.isTrue : Tristate.isFalse,
    );
  }
}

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
            child: AppGlassTheme(child: child!),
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
  expect(_libraryBar, findsOneWidget);
  expect(_indicator, findsOneWidget);
  expect(tester.widget<glass.AnimatedGlassIndicator>(_indicator).thickness, 0);
  expect(find.byType(RawMagnifier), findsNothing);
  _expectSelected(tester, tester.widget<AppLiquidTabBar>(_bar).currentIndex);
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
  final restingTab = _paintedTabRect(tester, to);
  final gesture = await tester.startGesture(tester.getCenter(_tab(to)));
  try {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final early = tester.widget<glass.AnimatedGlassIndicator>(_indicator);
    expect(early.thickness, greaterThan(0));

    await tester.pump(const Duration(milliseconds: 120));
    final held = tester.widget<glass.AnimatedGlassIndicator>(_indicator);
    expect(held.thickness, greaterThan(early.thickness));
    expect(held.thickness, lessThanOrEqualTo(1.1));
    final paintedTab = _paintedTabRect(tester, to);
    expect(paintedTab.width, greaterThan(restingTab.width));
    expect(paintedTab.height, greaterThan(restingTab.height));
    expect(paintedTab.width / restingTab.width, lessThan(1.10));
    expect(tester.getRect(_bar), originalBar);
    // The official bar accepts a standard tap on down; release only settles
    // its lens. The application page and its local draft remain mounted.
    expect(tester.widget<AppLiquidTabBar>(_bar).currentIndex, to);
    _expectSelected(tester, to);
    whileHeld();
  } finally {
    // 160ms exercises pointer pressure without crossing the long-press timeout.
    await gesture.up();
  }
  await tester.pumpAndSettle();
  expect(tester.widget<AppLiquidTabBar>(_bar).currentIndex, to);
  expect(
    tester.widget<glass.AnimatedGlassIndicator>(_indicator).thickness,
    closeTo(0, 0.001),
  );
  expect(find.byType(RawMagnifier), findsNothing);
  _expectSelected(tester, to);
  expect(tester.getRect(_bar), originalBar);
  final releasedTab = _paintedTabRect(tester, to);
  expect(releasedTab.width, closeTo(restingTab.width, 0.1));
  expect(releasedTab.height, closeTo(restingTab.height, 0.1));
  afterRelease();
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets(
    'secondary tabs submit once on press and reconcile intercepted selections',
    (tester) async {
      var selected = 0;
      var intercept = false;
      final requests = <int>[];
      final interceptions = <int>[];
      late StateSetter refresh;
      await _mount(
        tester,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: StatefulBuilder(
            builder: (context, setState) {
              refresh = setState;
              return AppLiquidTabBar(
                items: const [
                  LiquidGlassTabItem(icon: Icon(Icons.tune), label: 'Basic'),
                  LiquidGlassTabItem(
                    icon: Icon(Icons.widgets),
                    label: 'Models',
                  ),
                ],
                currentIndex: selected,
                onTap: (index) {
                  requests.add(index);
                  setState(() => selected = index);
                },
                onTapIntercept: (index) {
                  interceptions.add(index);
                  return intercept && index == 1;
                },
              );
            },
          ),
        ),
      );
      await _holdAndRelease(
        tester,
        from: 0,
        to: 1,
        whileHeld: () => expect(requests, [1]),
        afterRelease: () => expect(requests, [1]),
      );
      await _holdAndRelease(
        tester,
        from: 1,
        to: 0,
        whileHeld: () => expect(requests, [1, 0]),
        afterRelease: () => expect(requests, [1, 0]),
      );
      refresh(() => intercept = true);
      await tester.pump();
      final gesture = await tester.startGesture(tester.getCenter(_tab(1)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(requests, [1, 0]);
      _expectSelected(tester, 0);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(requests, [1, 0]);
      expect(interceptions, [1, 0, 1]);
      _expectSelected(tester, 0);
      expect(
        tester.widget<glass.AnimatedGlassIndicator>(_indicator).alignment,
        Alignment.centerLeft,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final side in ['left', 'right']) {
    testWidgets(
      'compact config tabs lift on hold and switch content on press, $side handed',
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
        expect(find.text('Nodes'), findsWidgets);
        expect(find.text('Quick'), findsWidgets);
        expect(find.bySemanticsLabel('Nodes'), findsOneWidget);
        expect(find.bySemanticsLabel('Quick'), findsOneWidget);
        expect(tester.getSize(_tab(0)).height, greaterThanOrEqualTo(44));
        expect(find.text('No configs yet'), findsOneWidget);

        await _holdAndRelease(
          tester,
          from: 0,
          to: 1,
          whileHeld: () {
            expect(find.text('No quick configs yet'), findsOneWidget);
            expect(find.text('No configs yet'), findsNothing);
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
          whileHeld: () => expect(find.text('No configs yet'), findsOneWidget),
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
        whileHeld: () => expect(_models, findsOneWidget),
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
        whileHeld: () => expect(_basic, findsOneWidget),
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
        whileHeld: () => expect(_basic, findsOneWidget),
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
        whileHeld: () => expect(_models, findsOneWidget),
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
        whileHeld: () => expect(_basic, findsOneWidget),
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
