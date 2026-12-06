import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:ffmpegpp_gui/widgets/option_menu_bar.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _panelKey = ValueKey('refinement-panel');

Widget _host(
  Brightness brightness,
  Widget Function(BuildContext) builder, {
  bool highContrast = false,
  bool disableAnimations = false,
}) => MaterialApp(
  theme: brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      highContrast: highContrast,
      disableAnimations: disableAnimations,
    ),
    child: AppGlassTheme(child: child!),
  ),
  home: Scaffold(
    body: Center(child: Builder(builder: builder)),
  ),
);

double _contrast(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  return a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
}

Color _menuFill(WidgetTester tester) => tester
    .widget<Material>(
      find.descendant(
        of: find.byKey(_panelKey),
        matching: find.byType(Material),
      ),
    )
    .color!;

class _RetainedField extends StatefulWidget {
  const _RetainedField();

  @override
  State<_RetainedField> createState() => _RetainedFieldState();
}

class _RetainedFieldState extends State<_RetainedField> {
  final controller = TextEditingController();
  final focusNode = FocusNode();

  @override
  void dispose() {
    controller.dispose();
    focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 160,
    child: TextField(controller: controller, focusNode: focusNode),
  );
}

void main() {
  bool? previousMobileOverride;

  setUp(() {
    previousMobileOverride = debugIsMobilePlatformOverride;
    resetDesktopGlassForTesting();
  });

  tearDown(() {
    debugIsMobilePlatformOverride = previousMobileOverride;
    resetDesktopGlassForTesting();
  });

  for (final mobile in [false, true]) {
    for (final brightness in Brightness.values) {
      for (final appearance in ['liquid', 'frosted', 'highlight']) {
        for (final clarity in [0.45, 0.95]) {
          testWidgets(
            '$mobile $brightness $appearance clarity $clarity menu keeps text legible',
            (tester) async {
              debugIsMobilePlatformOverride = mobile;
              late ColorScheme scheme;
              await tester.pumpWidget(
                _host(brightness, (context) {
                  scheme = Theme.of(context).colorScheme;
                  return SizedBox(
                    key: _panelKey,
                    width: 240,
                    child: optionMenuPanel(
                      context: context,
                      scheme: scheme,
                      appearance: appearance,
                      tuning: GlassTuning(clarity: clarity),
                      child: const SizedBox(height: 120),
                    ),
                  );
                }),
              );
              final fill = _menuFill(tester);
              expect(
                fill.a,
                lessThan(1),
                reason: 'Normal glass stays translucent',
              );
              for (final backdrop in [Colors.black, Colors.white]) {
                final composite = Color.alphaBlend(fill, backdrop);
                for (final rowFill in [
                  composite,
                  Color.alphaBlend(scheme.onSurface.withAlpha(14), composite),
                ]) {
                  for (final foreground in [
                    scheme.onSurface,
                    scheme.onSurfaceVariant,
                    scheme.error,
                  ]) {
                    expect(
                      _contrast(foreground, rowFill),
                      greaterThanOrEqualTo(4.5),
                      reason:
                          'Labels and destructive actions need contrast over $backdrop',
                    );
                  }
                  expect(
                    _contrast(scheme.primary, rowFill),
                    greaterThanOrEqualTo(3),
                    reason: 'The selected checkmark must stay distinct',
                  );
                }
              }
              expect(tester.takeException(), isNull);
            },
          );
        }

        testWidgets(
          '$mobile $brightness $appearance high contrast menu has an opaque scrim',
          (tester) async {
            debugIsMobilePlatformOverride = mobile;
            await tester.pumpWidget(
              _host(
                brightness,
                (context) => SizedBox(
                  key: _panelKey,
                  width: 240,
                  child: optionMenuPanel(
                    context: context,
                    scheme: Theme.of(context).colorScheme,
                    appearance: appearance,
                    tuning: const GlassTuning(clarity: 1),
                    child: const SizedBox(height: 120),
                  ),
                ),
                highContrast: true,
              ),
            );
            expect(_menuFill(tester).a, 1);
            expect(
              tester
                  .widgetList<BackdropFilter>(find.byType(BackdropFilter))
                  .where((filter) => filter.enabled),
              isEmpty,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }

      testWidgets(
        '$mobile $brightness menu contrast survives opening and reduced motion',
        (tester) async {
          debugIsMobilePlatformOverride = mobile;
          for (final disableAnimations in [false, true]) {
            late ColorScheme scheme;
            await tester.pumpWidget(
              _host(brightness, (context) {
                scheme = Theme.of(context).colorScheme;
                return SizedBox(
                  key: _panelKey,
                  width: 240,
                  child: optionMenuPanel(
                    context: context,
                    scheme: scheme,
                    appearance: 'liquid',
                    liveGlass: disableAnimations,
                    tuning: const GlassTuning(clarity: 0.95),
                    child: const SizedBox(height: 120),
                  ),
                );
              }, disableAnimations: disableAnimations),
            );
            final backdrop = brightness == Brightness.dark
                ? Colors.white
                : Colors.black;
            expect(
              _contrast(
                scheme.onSurfaceVariant,
                Color.alphaBlend(_menuFill(tester), backdrop),
              ),
              greaterThanOrEqualTo(4.5),
            );
            if (disableAnimations) {
              expect(_menuFill(tester).a, 1);
              expect(
                tester
                    .widgetList<BackdropFilter>(find.byType(BackdropFilter))
                    .where((filter) => filter.enabled),
                isEmpty,
                reason: 'Reduced motion removes sampling on both platforms',
              );
            }
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  // Sample the rendered face as well as the tint: a bright sheen can wash out
  // labels even when the underlying Material color passes its contrast check.
  for (final mobile in [false, true]) {
    for (final brightness in Brightness.values) {
      for (final appearance in ['liquid', 'highlight']) {
        testWidgets(
          '$mobile $brightness $appearance maximum lighting keeps face contrast',
          (tester) async {
            debugIsMobilePlatformOverride = mobile;
            final capture = GlobalKey();
            late ColorScheme scheme;
            await tester.pumpWidget(
              _host(brightness, (context) {
                scheme = Theme.of(context).colorScheme;
                return RepaintBoundary(
                  key: capture,
                  child: ColoredBox(
                    color: brightness == Brightness.dark
                        ? Colors.white
                        : Colors.black,
                    child: SizedBox(
                      width: 240,
                      child: optionMenuPanel(
                        context: context,
                        scheme: scheme,
                        appearance: appearance,
                        tuning: const GlassTuning(
                          blur: 0,
                          clarity: 0.95,
                          highlight: 1.6,
                          edge: 2,
                        ),
                        child: const SizedBox(height: 120),
                      ),
                    ),
                  ),
                );
              }),
            );
            final boundary =
                capture.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final samples = await tester.runAsync(() async {
              final image = await boundary.toImage();
              try {
                final bytes = (await image.toByteData(
                  format: ui.ImageByteFormat.rawRgba,
                ))!;
                return [
                  for (final y in [18, 60, 102])
                    for (final x in [24, 120, 216])
                      (
                        x: x,
                        y: y,
                        color: Color.fromARGB(
                          255,
                          bytes.getUint8((y * image.width + x) * 4),
                          bytes.getUint8((y * image.width + x) * 4 + 1),
                          bytes.getUint8((y * image.width + x) * 4 + 2),
                        ),
                      ),
                ];
              } finally {
                image.dispose();
              }
            });
            for (final sample in samples!) {
              final selected = Color.alphaBlend(
                scheme.onSurface.withAlpha(14),
                sample.color,
              );
              for (final foreground in [
                scheme.onSurfaceVariant,
                scheme.error,
              ]) {
                expect(
                  _contrast(foreground, selected),
                  greaterThanOrEqualTo(4.5),
                  reason:
                      '$foreground over selected face $selected '
                      '(base ${sample.color}) at (${sample.x}, ${sample.y})',
                );
              }
              expect(
                _contrast(scheme.primary, selected),
                greaterThanOrEqualTo(3),
                reason:
                    'Checkmark ${scheme.primary} over selected face $selected '
                    'at (${sample.x}, ${sample.y})',
              );
            }
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final style in ['liquid', 'blur', 'theme', 'gray']) {
    for (final pressable in [false, true]) {
      testWidgets(
        '$style pressable $pressable retains field state through accessibility changes',
        (tester) async {
          debugIsMobilePlatformOverride = true;
          final state = AppState()..config.pillStyle = style;
          addTearDown(state.dispose);
          final surface = MobileGlassPill(
            pressable: pressable,
            child: const _RetainedField(),
          );
          Future<void> mount({
            bool reduced = false,
            bool highContrast = false,
          }) async {
            await tester.pumpWidget(
              ChangeNotifierProvider<AppState>.value(
                value: state,
                child: _host(
                  Brightness.dark,
                  (_) => surface,
                  disableAnimations: reduced,
                  highContrast: highContrast,
                ),
              ),
            );
          }

          await mount();
          final original = tester.state<_RetainedFieldState>(
            find.byType(_RetainedField),
          );
          await tester.enterText(find.byType(TextField), 'Keep this draft');
          expect(original.focusNode.hasPrimaryFocus, isTrue);
          for (final mode in [
            (reduced: true, highContrast: false),
            (reduced: false, highContrast: false),
            (reduced: false, highContrast: true),
            (reduced: true, highContrast: true),
            (reduced: false, highContrast: false),
          ]) {
            await mount(reduced: mode.reduced, highContrast: mode.highContrast);
            expect(tester.state(find.byType(_RetainedField)), same(original));
            expect(original.controller.text, 'Keep this draft');
            expect(original.focusNode.hasPrimaryFocus, isTrue);
            if (mode.reduced || mode.highContrast) {
              expect(find.byType(BackdropFilter), findsNothing);
            }
            expect(tester.takeException(), isNull);
          }
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  for (final withShadow in [false, true]) {
    testWidgets(
      'mobile backdrop shadow $withShadow retains state as filters are removed',
      (tester) async {
        debugIsMobilePlatformOverride = true;
        Future<void> mount({bool reduced = false, double sigma = 12}) async {
          await tester.pumpWidget(
            _host(
              Brightness.dark,
              (_) => LiquidGlassBackdrop(
                borderRadius: BorderRadius.circular(22),
                sigma: sigma,
                shadow: withShadow
                    ? const BoxShadow(blurRadius: 12, offset: Offset(0, 4))
                    : null,
                child: const _RetainedField(),
              ),
              disableAnimations: reduced,
            ),
          );
        }

        await mount();
        final original = tester.state<_RetainedFieldState>(
          find.byType(_RetainedField),
        );
        await tester.enterText(find.byType(TextField), 'A focused draft');
        for (final mode in [
          (reduced: true, sigma: 12.0),
          (reduced: false, sigma: 12.0),
          (reduced: false, sigma: 0.0),
          (reduced: false, sigma: 12.0),
        ]) {
          await mount(reduced: mode.reduced, sigma: mode.sigma);
          expect(tester.state(find.byType(_RetainedField)), same(original));
          expect(original.controller.text, 'A focused draft');
          expect(original.focusNode.hasPrimaryFocus, isTrue);
          expect(
            find.byType(BackdropFilter),
            mode.reduced || mode.sigma == 0 ? findsNothing : findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final brightness in Brightness.values) {
    for (final liquid in [false, true]) {
      testWidgets(
        '$brightness liquid $liquid mobile pill stays opaque in high contrast',
        (tester) async {
          debugIsMobilePlatformOverride = true;
          await tester.pumpWidget(
            _host(
              brightness,
              (context) => MobileGlassSurface(
                borderRadius: BorderRadius.circular(22),
                tuning: const GlassTuning(clarity: 1),
                opacity: 0,
                liquid: liquid,
                child: const SizedBox(width: 180, height: 44),
              ),
              highContrast: true,
            ),
          );
          final decoration = tester
              .widgetList<DecoratedBox>(
                find.descendant(
                  of: find.byType(MobileGlassSurface),
                  matching: find.byType(DecoratedBox),
                ),
              )
              .map((box) => box.decoration)
              .whereType<BoxDecoration>()
              .single;
          expect(decoration.gradient, isNull);
          expect(decoration.color?.a, 1);
          expect(find.byType(BackdropFilter), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
