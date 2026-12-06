import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_mobile_nav.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Widget _host(AppState? state, Widget child, {ThemeData? theme}) {
  final app = MaterialApp(
    theme: theme,
    builder: (context, navigator) => glass.GlassTheme(
      data: glass.GlassThemeData.ios27(
        brightness: Theme.of(context).brightness,
      ),
      child: glass.GlassAccessibilityScope(child: navigator!),
    ),
    home: Scaffold(body: Center(child: child)),
  );
  return state == null
      ? app
      : ChangeNotifierProvider<AppState>.value(value: state, child: app);
}

void main() {
  late AppState state;
  bool? previousMobileOverride;

  setUp(() {
    previousMobileOverride = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
    state = AppState()..config.language = 'en';
    state.config
      ..mobileNavLiquidGlassEnabled = true
      ..navStyle = 'liquid'
      ..selectionIndicatorStyle = 'liquid';
  });

  tearDown(() {
    state.dispose();
    debugIsMobilePlatformOverride = previousMobileOverride;
  });

  AppLiquidTabBar bar() => AppLiquidTabBar(
    currentIndex: 0,
    onTap: (_) {},
    items: const [
      LiquidGlassTabItem(icon: Icon(Icons.folder), label: 'Projects'),
      LiquidGlassTabItem(icon: Icon(Icons.list), label: 'Queue'),
    ],
  );

  testWidgets('liquid bar uses the neutral iOS 27 optical preset', (
    tester,
  ) async {
    await tester.pumpWidget(_host(state, SizedBox(width: 320, child: bar())));
    final native = tester.widget<glass.GlassTabBar>(
      find.byType(glass.GlassTabBar),
    );
    final tint = native.settings!.glassColor;
    // The library owns its calibrated neutral regular material, not the old
    // hosted bar's hardcoded FAFAFA film or an app-accent background.
    expect(tint.r, closeTo(tint.g, 0.001));
    expect(tint.g, closeTo(tint.b, 0.001));
    expect(tint.a, inExclusiveRange(0, 1));
    expect(
      native.settings!.thickness,
      glass.LiquidGlassSettings.ios27Light.thickness,
    );
    expect(native.settings!.frost, glass.LiquidGlassSettings.ios27Light.frost);
    final scheme = Theme.of(tester.element(find.byType(AppLiquidTabBar)))
        .colorScheme;
    expect(native.selectedIconColor, scheme.onSurface);
    expect(native.selectedLabelColor, scheme.onSurface);
    expect(find.text('Projects'), findsWidgets);
    expect(find.text('Queue'), findsWidgets);
  });

  testWidgets(
    'theme-following glass adds a restrained tint but keeps neutral labels',
    (tester) async {
      state.config
        ..glassFollowTheme = true
        ..useThemeColor = true;
      final theme = ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.purple),
      );
      await tester.pumpWidget(
        _host(state, SizedBox(width: 320, child: bar()), theme: theme),
      );
      final native = tester.widget<glass.GlassTabBar>(
        find.byType(glass.GlassTabBar),
      );
      final tint = native.settings!.glassColor;
      expect(
        (tint.r - tint.g).abs() + (tint.g - tint.b).abs(),
        greaterThan(0.001),
      );
      // Tint is optional and slight; it must not recolor every tab or replace the
      // regular optical preset with an opaque saturated theme-colored platter.
      expect(tint.a, inExclusiveRange(0, 1));
      expect(
        native.settings!.frost,
        glass.LiquidGlassSettings.ios27Light.frost,
      );
      expect(native.selectedIconColor, theme.colorScheme.onSurface);
      expect(native.selectedLabelColor, theme.colorScheme.onSurface);
    },
  );

  testWidgets(
    'without AppState the shared bar keeps its library default and named tabs',
    (tester) async {
      await tester.pumpWidget(_host(null, SizedBox(width: 320, child: bar())));
      expect(find.byType(glass.GlassTabBar), findsOneWidget);
      expect(find.bySemanticsLabel('Projects'), findsOneWidget);
      expect(find.bySemanticsLabel('Queue'), findsOneWidget);
      expect(find.text('Projects'), findsWidgets);
      expect(find.text('Queue'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
