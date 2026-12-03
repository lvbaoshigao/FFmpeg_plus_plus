import 'dart:async';

import 'package:ffmpegpp_gui/app.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:ffmpegpp_gui/widgets/polygon_morph_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _StartupState extends AppState {
  _StartupState({bool disableAnimations = true}) {
    config
      ..language = 'en'
      ..disableAnimations = disableAnimations
      ..autoCheckUpdate = false
      ..navStyle = 'gray'
      ..cardStyle = 'gray'
      ..menuStyle = 'gray'
      ..pillStyle = 'gray';
  }

  bool ready = false;

  @override
  bool get initialized => ready;

  @override
  bool get configLoaded => true;

  void finish() {
    ready = true;
    notifyListeners();
  }

  void changeTheme() {
    config.darkMode = !config.darkMode;
    notifyListeners();
  }
}

class _StartupConfig extends ConfigService {
  _StartupConfig() {
    config
      ..language = 'en'
      ..disableAnimations = true
      ..autoCheckUpdate = false;
  }

  final history = Completer<List<Map<String, dynamic>>>();

  @override
  Future<void> load() async {}

  @override
  Future<List<Map<String, dynamic>>> loadTaskHistory() => history.future;
}

class _FailedProcess extends NativeProcessManager {
  @override
  Future<void> start(String serverPath) async {
    throw StateError('Backend unavailable');
  }
}

class _FailedStartupState extends AppState {
  final memoryConfig = _StartupConfig();
  final failedProcess = _FailedProcess();

  @override
  ConfigService get configService => memoryConfig;

  @override
  NativeProcessManager get pythonProcess => failedProcess;
}

Future<void> _mount(
  WidgetTester tester,
  AppState state, {
  Duration Function()? startupElapsed,
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: FfmpegppApp(startupElapsed: startupElapsed),
    ),
  );
}

void main() {
  testWidgets('fast initialization enters the main shell without a loader', (
    tester,
  ) async {
    final state = _StartupState();
    await _mount(tester, state);
    expect(find.byType(PolygonMorphLoader), findsNothing);
    await tester.pump(const Duration(milliseconds: 1999));
    expect(find.byType(PolygonMorphLoader), findsNothing);

    state.finish();
    await tester.pump();
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.byType(PolygonMorphLoader), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(find.byType(PolygonMorphLoader), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'initialization over two seconds shows a loader on its first frame',
    (tester) async {
      final state = _StartupState();
      await _mount(
        tester,
        state,
        startupElapsed: () => const Duration(seconds: 3),
      );
      final loader = tester.widget<PolygonMorphLoader>(
        find.byType(PolygonMorphLoader),
      );
      expect(loader.hollow, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('initialization already at 1.5 seconds only waits another 0.5', (
    tester,
  ) async {
    final state = _StartupState();
    final startedAt = tester.binding.clock.now().subtract(
      const Duration(milliseconds: 1500),
    );
    await _mount(
      tester,
      state,
      startupElapsed: () => tester.binding.clock.now().difference(startedAt),
    );
    expect(find.byType(PolygonMorphLoader), findsNothing);
    await tester.pump(const Duration(milliseconds: 499));
    expect(find.byType(PolygonMorphLoader), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byType(PolygonMorphLoader), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'slow initialization shows only a solid loader after two seconds',
    (tester) async {
      final state = _StartupState(disableAnimations: false);
      await _mount(tester, state);
      expect(find.byType(PolygonMorphLoader), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(const Duration(milliseconds: 1999));
      expect(find.byType(PolygonMorphLoader), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      final loader = tester.widget<PolygonMorphLoader>(
        find.byType(PolygonMorphLoader),
      );
      expect(loader.hollow, isFalse);
      expect(find.byType(Image), findsNothing);
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      state.finish();
      await tester.pump();
      expect(find.byType(AppShell), findsOneWidget);
      expect(find.byType(PolygonMorphLoader), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('restoring a theme does not restart the loading delay', (
    tester,
  ) async {
    final state = _StartupState();
    await _mount(tester, state);
    await tester.pump(const Duration(seconds: 1));
    state.changeTheme();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 999));
    expect(find.byType(PolygonMorphLoader), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byType(PolygonMorphLoader), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unmounting before the delay cancels pending loading work', (
    tester,
  ) async {
    final state = _StartupState();
    await _mount(tester, state);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    expect(find.byType(PolygonMorphLoader), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed initialization exits the delayed loading screen', (
    tester,
  ) async {
    final state = _FailedStartupState();
    await _mount(tester, state);
    final startup = state.init('unavailable-test-backend');
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(PolygonMorphLoader), findsOneWidget);

    state.memoryConfig.history.complete([]);
    await tester.pump();
    await startup;
    await tester.pump();
    expect(state.initialized, isTrue);
    expect(state.envOk, isFalse);
    expect(
      state.logEntries.map((entry) => entry.message),
      contains(contains('库路径：unavailable-test-backend')),
    );
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.byType(PolygonMorphLoader), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
