import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/ai_settings_mobile.dart';
import 'package:ffmpegpp_gui/pages/container_detail_page.dart';
import 'package:ffmpegpp_gui/pages/project_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_alert_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _MemoryConfig extends ConfigService {
  AppConfig _memory = AppConfig()
    ..language = 'en'
    ..editMode = 0
    ..cardStyle = 'gray'
    ..glassEffect = 'gray'
    ..menuStyle = 'gray'
    ..pillStyle = 'gray'
    ..navStyle = 'gray'
    ..disableAnimations = false
    ..saveLogs = false;

  @override
  AppConfig get config => _memory;

  @override
  Future<void> update(AppConfig Function(AppConfig) transform) async {
    _memory = transform(_memory);
  }

  @override
  Future<void> save() async {}

  @override
  Future<void> flush() async {}

  @override
  void dispose() {}
}

class _DialogState extends AppState {
  final _memoryConfig = _MemoryConfig();

  @override
  ConfigService get configService => _memoryConfig;
}

Finder get _dialog => find.byType(AppAlertDialog);

Finder get _dialogField =>
    find.descendant(of: _dialog, matching: find.byType(TextField));

Finder _dialogAction(String label) =>
    find.descendant(of: _dialog, matching: find.text(label));

Future<ValueNotifier<ThemeMode>> _pumpPage(
  WidgetTester tester,
  _DialogState state,
  Widget page,
) async {
  final oldMobile = debugIsMobilePlatformOverride;
  debugIsMobilePlatformOverride = false;
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  final themeMode = ValueNotifier(ThemeMode.dark);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
    themeMode.dispose();
    debugIsMobilePlatformOverride = oldMobile;
    tester.view.reset();
  });
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: themeMode,
        builder: (context, mode, child) => MaterialApp(
          theme: AppTheme.light(glassEffect: 'gray'),
          darkTheme: AppTheme.dark(glassEffect: 'gray'),
          themeMode: mode,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: false),
            child: child!,
          ),
          home: child,
        ),
        child: page,
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return themeMode;
}

Future<void> _closeWithAnimation(
  WidgetTester tester,
  ValueNotifier<ThemeMode> themeMode,
  String action,
) async {
  final context = tester.element(_dialog);
  final route = ModalRoute.of(context)!;
  expect(MediaQuery.disableAnimationsOf(context), isFalse);
  expect(route.reverseTransitionDuration, greaterThan(Duration.zero));
  await tester.tap(_dialogAction(action));
  await tester.pump();
  expect(_dialog, findsOneWidget);
  expect(route.animation!.status, AnimationStatus.reverse);
  expect(tester.takeException(), isNull);

  // A pop result arrives before the exit animation unmounts the text field.
  // Rebuild its inherited theme during that interval to exercise its listeners.
  themeMode.value = themeMode.value == ThemeMode.dark
      ? ThemeMode.light
      : ThemeMode.dark;
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 40));
  expect(_dialog, findsOneWidget);
  expect(tester.takeException(), isNull);
  await tester.pumpAndSettle();
  expect(_dialog, findsNothing);
  expect(tester.takeException(), isNull);
}

Future<void> _openEmptyContainer(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('project_container')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Empty Container'));
  await tester.pumpAndSettle();
  expect(_dialog, findsOneWidget);
}

Future<void> _openProxy(WidgetTester tester) async {
  final entry = find.text('Network Proxy');
  await tester.ensureVisible(entry);
  await tester.pumpAndSettle();
  await tester.tap(entry);
  await tester.pumpAndSettle();
  expect(_dialog, findsOneWidget);
}

void main() {
  for (final submit in [true, false]) {
    testWidgets(
      'project empty container ${submit ? 'creation' : 'cancellation'} survives animated dismissal',
      (tester) async {
        final state = _DialogState();
        final themeMode = await _pumpPage(tester, state, const ProjectPage());
        await _openEmptyContainer(tester);
        await tester.enterText(_dialogField, '  New empty container  ');
        await _closeWithAnimation(
          tester,
          themeMode,
          submit ? 'Create' : 'Cancel',
        );
        if (submit) {
          expect(state.containers.single.name, 'New empty container');
          expect(state.containers.single.items, isEmpty);
        } else {
          expect(state.containers, isEmpty);
        }
      },
    );

    testWidgets(
      'container rename ${submit ? 'confirmation' : 'cancellation'} survives animated dismissal',
      (tester) async {
        final state = _DialogState()..addEmptyContainer('Original name');
        final id = state.containers.single.id;
        final themeMode = await _pumpPage(
          tester,
          state,
          ContainerDetailPage(containerId: id),
        );
        await tester.tap(find.byTooltip('Rename'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(_dialogField).controller!.text,
          'Original name',
        );
        await tester.enterText(_dialogField, '  Renamed container  ');
        await _closeWithAnimation(tester, themeMode, submit ? 'OK' : 'Cancel');
        expect(
          state.containers.single.name,
          submit ? 'Renamed container' : 'Original name',
        );
      },
    );
  }

  testWidgets(
    'provider proxy validates, submits and cancels with exit animation',
    (tester) async {
      final state = _DialogState();
      final profile = AiProfile(
        id: 'proxy-provider',
        name: 'Proxy provider',
        apiUrl: 'https://example.com/v1',
        proxyUrl: 'http://saved.example:7890',
      );
      state.config.aiProfiles = [profile];
      final themeMode = await _pumpPage(
        tester,
        state,
        MobileAiProviderDetailPage(profileId: profile.id),
      );
      await _openProxy(tester);
      await tester.enterText(_dialogField, 'invalid-proxy');
      await tester.tap(_dialogAction('Save'));
      await tester.pumpAndSettle();
      expect(_dialog, findsOneWidget);
      expect(find.textContaining('Enter a valid HTTP(S) URL'), findsOneWidget);
      expect(tester.takeException(), isNull);

      const proxy = 'http://127.0.0.1:7890';
      await tester.enterText(_dialogField, proxy);
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter a valid HTTP(S) URL'), findsNothing);
      expect(tester.widget<TextField>(_dialogField).controller!.text, proxy);
      await _closeWithAnimation(tester, themeMode, 'Save');
      expect(find.text(proxy), findsOneWidget);
      // The provider page owns a draft until its own Save action is selected.
      expect(
        state.config.aiProfiles.single.proxyUrl,
        'http://saved.example:7890',
      );

      await _openProxy(tester);
      expect(tester.widget<TextField>(_dialogField).controller!.text, proxy);
      await tester.enterText(_dialogField, 'http://discard.example:8080');
      await _closeWithAnimation(tester, themeMode, 'Cancel');
      expect(find.text(proxy), findsOneWidget);
      expect(find.text('http://discard.example:8080'), findsNothing);
      expect(
        state.config.aiProfiles.single.proxyUrl,
        'http://saved.example:7890',
      );
    },
  );
}
