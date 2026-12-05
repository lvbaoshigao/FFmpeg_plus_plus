import 'package:ffmpegpp_gui/app.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Widget _host(AppState state, List<String> shells) =>
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Column(
          children: [
            for (final id in shells)
              Expanded(
                key: ValueKey(id),
                child: AppShell(
                  mobile: true,
                  pageBuilder: (_, _) => const SizedBox.shrink(),
                ),
              ),
          ],
        ),
      ),
    );

AppState _state(WidgetTester tester) {
  tester.view.physicalSize = const Size(420, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = AppState();
  state.config
    ..language = 'en'
    ..autoCheckUpdate = false
    ..navStyle = 'gray'
    ..cardStyle = 'gray'
    ..menuStyle = 'gray'
    ..pillStyle = 'gray';
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });
  return state;
}

void main() {
  testWidgets('unmounting the shell releases its registered task callback', (
    tester,
  ) async {
    final state = _state(tester);
    await tester.pumpWidget(_host(state, ['original']));
    await tester.pump();
    expect(state.onTaskFinished, isNotNull);

    await tester.pumpWidget(_host(state, []));
    await tester.pump();
    expect(state.onTaskFinished, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposing an old shell preserves a newer shell callback', (
    tester,
  ) async {
    final state = _state(tester);
    await tester.pumpWidget(_host(state, ['original']));
    await tester.pump();
    final original = state.onTaskFinished;
    expect(original, isNotNull);

    await tester.pumpWidget(_host(state, ['original', 'replacement']));
    await tester.pump();
    final replacement = state.onTaskFinished;
    expect(replacement, isNotNull);
    expect(identical(replacement, original), isFalse);

    await tester.pumpWidget(_host(state, ['replacement']));
    await tester.pump();
    expect(identical(state.onTaskFinished, replacement), isTrue);

    await tester.pumpWidget(_host(state, []));
    await tester.pump();
    expect(state.onTaskFinished, isNull);
    expect(tester.takeException(), isNull);
  });
}
