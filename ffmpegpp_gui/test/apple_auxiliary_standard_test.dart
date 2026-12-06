import 'package:ffmpegpp_gui/pages/ads_page.dart';
import 'package:ffmpegpp_gui/pages/credits_page.dart';
import 'package:ffmpegpp_gui/pages/keybinding_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Widget _host(AppState state, Widget page) =>
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, navigator) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(2),
            disableAnimations: true,
          ),
          child: AppGlassTheme(child: navigator!),
        ),
        home: page,
      ),
    );

void main() {
  setUp(() => debugIsMobilePlatformOverride = true);
  tearDown(() => debugIsMobilePlatformOverride = null);

  testWidgets('auxiliary pages remain readable at 320px and double text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState();
    state.config
      ..language = 'en'
      ..autoCheckUpdate = false
      ..backgroundImage = ''
      ..cardStyle = 'liquid';
    addTearDown(state.dispose);
    for (final page in [const AdsPage(), const CreditsPage()]) {
      await tester.pumpWidget(_host(state, page));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    final licenses = find.text('MIT License');
    expect(licenses, findsWidgets);
    for (final license in tester.widgetList<Text>(licenses)) {
      expect(license.style!.fontSize, greaterThanOrEqualTo(11));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('shortcut editor has 44px touch actions without title overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState();
    state.config.language = 'en';
    addTearDown(state.dispose);
    await tester.pumpWidget(
      _host(
        state,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showKeybindingDialog(context, isZh: false),
              child: const Text('Shortcuts'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Shortcuts'));
    await tester.pumpAndSettle();
    expect(find.text('Keyboard Shortcuts'), findsOneWidget);
    final editButtons = find.byTooltip('Edit');
    expect(editButtons, findsWidgets);
    for (final button in editButtons.evaluate()) {
      final box = tester.getSize(find.byWidget(button.widget));
      expect(box.width, greaterThanOrEqualTo(44));
      expect(box.height, greaterThanOrEqualTo(44));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
