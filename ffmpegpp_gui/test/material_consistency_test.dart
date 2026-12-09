import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/theme/app_surface_style.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_alert_dialog.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:ffmpegpp_gui/widgets/glass_panel.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:ffmpegpp_gui/widgets/reading_glass_surface.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const shotKey = ValueKey('surface-matrix');

class SurfaceState extends AppState {
  final settings = AppConfig(cardMaterial: CardMaterial.transparentLiquidGlass);
  @override
  AppConfig get config => settings;
  void useMaterial(CardMaterial material) {
    settings.cardMaterial = material;
    notifyListeners();
  }
}

Future<void> pumpSurface(
  WidgetTester tester,
  SurfaceState state, {
  Brightness brightness = Brightness.dark,
  bool highContrast = false,
  AppThemePreset themePreset = AppThemePreset.liquidGlass,
  Size size = const Size(900, 590),
  double scale = 1,
}) async {
  debugIsMobilePlatformOverride = false;
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        themeAnimationDuration: Duration.zero,
        theme: brightness == Brightness.dark
            ? AppTheme.dark(fontFamily: 'QABody', themePreset: themePreset)
            : AppTheme.light(fontFamily: 'QABody', themePreset: themePreset),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            highContrast: highContrast,
            disableAnimations: true,
            textScaler: TextScaler.linear(scale),
          ),
          child: AppGlassTheme(child: child!),
        ),
        home: RepaintBoundary(
          key: shotKey,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF235973),
                  Color(0xFF6A9E9E),
                  Color(0xFFB1789B),
                ],
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  const GlassTopBar(
                    title: Text('Settings'),
                    center: TextField(
                      decoration: InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search settings...',
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(22),
                      child: AppCard(
                        style: 'liquid',
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Media Toolkit',
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Three nodes for audio, video and images.',
                            ),
                            const SizedBox(height: 20),
                            const Text('Plugin loaded successfully.'),
                            const Spacer(),
                            Builder(
                              builder: (context) => Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton(
                                    style: AppDialogAction.styleOf(
                                      context,
                                      AppDialogActionRole.cancel,
                                    ),
                                    onPressed: () {},
                                    child: const Text('Close'),
                                  ),
                                  FilledButton(
                                    style: AppDialogAction.styleOf(
                                      context,
                                      AppDialogActionRole.primary,
                                    ),
                                    onPressed: () {},
                                    child: const Text('Convert to new format'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> capture(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(shotKey),
    );
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('docs/verification/materials/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

ButtonStyle actionStyle(WidgetTester tester, AppDialogActionRole role) =>
    role == AppDialogActionRole.primary
    ? tester.widget<FilledButton>(find.byType(FilledButton)).style!
    : tester.widget<OutlinedButton>(find.byType(OutlinedButton)).style!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = await File(
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
    ).readAsBytes();
    await (FontLoader(
      'QABody',
    )..addFont(Future.value(ByteData.sublistView(font)))).load();
  });
  tearDown(() {
    debugIsMobilePlatformOverride = null;
  });
  testWidgets('capture rendered material matrix', (tester) async {
    final state = SurfaceState();
    addTearDown(state.dispose);
    for (final brightness in Brightness.values) {
      for (final material in CardMaterial.values) {
        state.useMaterial(material);
        await pumpSurface(tester, state, brightness: brightness);
        expect(tester.takeException(), isNull);
        await capture(tester, '${brightness.name}-${material.name}');
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  testWidgets(
    'changing material and resizing preserves search text and focus',
    (tester) async {
      final state = SurfaceState();
      addTearDown(state.dispose);
      await pumpSurface(tester, state);
      await tester.enterText(find.byType(TextField), 'keep this query');
      final field = tester.state(find.byType(EditableText));
      final focus = FocusManager.instance.primaryFocus;
      for (final material in CardMaterial.values) {
        state.useMaterial(material);
        await tester.pump();
        expect(tester.state(find.byType(EditableText)), same(field));
        expect(find.text('keep this query'), findsOneWidget);
        expect(FocusManager.instance.primaryFocus, same(focus));
      }
      tester.view.physicalSize = const Size(480, 800);
      await tester.pump();
      expect(tester.state(find.byType(EditableText)), same(field));
      expect(FocusManager.instance.primaryFocus, same(focus));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('compact enlarged top bar renders without overflow', (
    tester,
  ) async {
    final state = SurfaceState();
    addTearDown(state.dispose);
    for (final material in CardMaterial.values) {
      state.useMaterial(material);
      await pumpSurface(tester, state, size: const Size(480, 800), scale: 1.6);
      expect(tester.takeException(), isNull);
    }
    await capture(tester, 'compact-large-text');
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'dialog buttons follow independent card material across presets',
    (tester) async {
      final state = SurfaceState();
      addTearDown(state.dispose);
      for (final preset in AppThemePreset.values) {
        for (final material in CardMaterial.values) {
          state.useMaterial(material);
          await pumpSurface(tester, state, themePreset: preset);
          for (final role in [
            AppDialogActionRole.cancel,
            AppDialogActionRole.primary,
          ]) {
            final fill = actionStyle(
              tester,
              role,
            ).backgroundColor!.resolve({})!;
            expect(
              fill.a == 1,
              material == CardMaterial.solid,
              reason: '${preset.name}/${material.name}',
            );
          }
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('top bar follows all four card materials', (tester) async {
    final state = SurfaceState();
    addTearDown(state.dispose);
    for (final material in CardMaterial.values) {
      state.useMaterial(material);
      await pumpSurface(tester, state);
      expect(
        find.descendant(
          of: find.byType(GlassTopBar),
          matching: find.byType(AppCard),
        ),
        findsOneWidget,
        reason: 'top bar must honor ${material.name}',
      );
      if (material == CardMaterial.transparentLiquidGlass) {
        expect(find.byType(ReadingGlassSurface), findsNWidgets(2));
      }
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'glass modal actions retain translucent fills and safe disabled state',
    (tester) async {
      final state = SurfaceState();
      addTearDown(state.dispose);
      await pumpSurface(tester, state);
      for (final role in [
        AppDialogActionRole.cancel,
        AppDialogActionRole.primary,
      ]) {
        final style = actionStyle(tester, role);
        final enabled = style.backgroundColor!.resolve({})!;
        final disabled = style.backgroundColor!.resolve({
          WidgetState.disabled,
        })!;
        expect(enabled.a, lessThan(0.6));
        expect(disabled.a, lessThanOrEqualTo(enabled.a));
        expect(style.side!.resolve({})!.color.a, greaterThan(0));
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('high contrast keeps top bar cards and actions opaque', (
    tester,
  ) async {
    final state = SurfaceState();
    addTearDown(state.dispose);
    await pumpSurface(tester, state, highContrast: true);
    for (final role in [
      AppDialogActionRole.cancel,
      AppDialogActionRole.primary,
    ]) {
      expect(actionStyle(tester, role).backgroundColor!.resolve({})!.a, 1);
    }
    expect(find.byType(ReadingGlassSurface), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('menu appearance follows the independent card material', () {
    for (final material in CardMaterial.values) {
      final theme = AppTheme.dark(
        themePreset: AppThemePreset.liquidGlass,
        menuEffect: material.surfaceStyle,
      );
      final expected = switch (material) {
        CardMaterial.liquidGlass ||
        CardMaterial.transparentLiquidGlass => 'liquid',
        CardMaterial.frosted => 'frosted',
        CardMaterial.solid => 'theme',
      };
      expect(
        theme.extension<AppSurfaceTheme>()!.menuAppearance,
        expected,
        reason: material.name,
      );
    }
  });

  testWidgets('floating bubbles render with the selected card material', (
    tester,
  ) async {
    final state = SurfaceState();
    addTearDown(state.dispose);
    debugIsMobilePlatformOverride = false;
    for (final material in CardMaterial.values) {
      state.useMaterial(material);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: AppTheme.dark(themePreset: AppThemePreset.liquidGlass),
            builder: (context, child) => AppGlassTheme(child: child!),
            home: Scaffold(
              body: Center(
                child: MobileGlassPill(
                  key: ValueKey('floating-bubble-${material.name}'),
                  child: const Text('Floating bubble'),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: material.name);
      if (material == CardMaterial.transparentLiquidGlass) {
        expect(
          find.descendant(
            of: find.byType(MobileGlassPill),
            matching: find.byType(ReadingGlassSurface),
          ),
          findsOneWidget,
        );
      }
      if (material == CardMaterial.frosted) {
        expect(
          find.descendant(
            of: find.byType(MobileGlassPill),
            matching: find.byType(MobileSmokeGlassSurface),
          ),
          findsOneWidget,
        );
      }
    }
    debugIsMobilePlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
