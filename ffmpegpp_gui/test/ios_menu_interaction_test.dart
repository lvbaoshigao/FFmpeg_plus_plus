import 'dart:ui' show SemanticsAction, Tristate;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/animated_popup.dart';
import 'package:ffmpegpp_gui/widgets/app_dropdown.dart';
import 'package:ffmpegpp_gui/widgets/app_menu_transition.dart';
import 'package:ffmpegpp_gui/widgets/option_menu_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _MenuState extends ChangeNotifier implements AppState {
  _MenuState(String appearance)
    : config = AppConfig()..dropdownAppearance = appearance;
  @override
  final AppConfig config;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _items = [
  AppDropdownItem('liquid', '液态玻璃', icon: Icons.water_drop_outlined),
  AppDropdownItem('frosted', '磨砂玻璃', icon: Icons.blur_on),
  AppDropdownItem('solid', '实心', icon: Icons.square_outlined),
];

Future<void> _mount(
  WidgetTester tester, {
  ValueChanged<String>? onChanged,
  String appearance = 'frosted',
  Brightness brightness = Brightness.light,
  double textScale = 1,
  bool reducedMotion = false,
  bool highContrast = false,
  TextDirection direction = TextDirection.ltr,
  List<AppDropdownItem<String>> items = _items,
  bool? searchable,
  Widget? child,
}) async {
  final state = _MenuState(appearance);
  addTearDown(state.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: brightness == Brightness.dark
            ? AppTheme.dark()
            : AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reducedMotion,
            highContrast: highContrast,
          ),
          child: Directionality(textDirection: direction, child: child!),
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 80, 16, 0),
              child:
                  child ??
                  AppDropdown<String>(
                    label: '界面材质',
                    value: 'liquid',
                    items: items,
                    searchable: searchable,
                    onChanged: onChanged ?? (_) {},
                  ),
            ),
          ),
        ),
      ),
    ),
  );
}

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  setUp(() => debugIsMobilePlatformOverride = true);
  tearDown(() => debugIsMobilePlatformOverride = null);

  testWidgets(
    'selection menu has a leading check slot, trailing icons and compact panel',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final semantics = tester.ensureSemantics();
      await _mount(tester);
      await tester.tap(find.byType(AppDropdown<String>));
      await tester.pumpAndSettle();
      final panel = _key('app-menu-panel');
      expect(panel, findsOneWidget);
      expect(tester.getSize(panel).width, lessThan(360));
      final rowSemantics = tester
          .getSemantics(_key('app-menu-choice-liquid'))
          .getSemanticsData();
      expect(rowSemantics.flagsCollection.isSelected, Tristate.isTrue);
      expect(rowSemantics.label, contains('液态玻璃'));
      expect(
        tester.getSize(_key('app-menu-choice-liquid')).height,
        greaterThanOrEqualTo(44),
      );
      expect(
        tester.getCenter(_key('app-menu-check-liquid')).dx,
        lessThan(tester.getCenter(find.text('液态玻璃').last).dx),
      );
      expect(
        tester.getCenter(_key('app-menu-icon-liquid')).dx,
        greaterThan(tester.getCenter(find.text('液态玻璃').last).dx),
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets(
    'glass remains active in opening frames and cancel can reverse into reopen',
    (tester) async {
      var changes = 0;
      await _mount(tester, onChanged: (_) => changes++);
      final trigger = find.byType(AppDropdown<String>);
      await tester.tap(trigger);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byType(BackdropFilter), findsWidgets);
      expect(_key('app-menu-panel'), findsOneWidget);
      await tester.tapAt(const Offset(4, 4));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tapAt(tester.getCenter(_key('app-menu-trigger')));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(_key('app-menu-panel'), findsOneWidget);
      expect(changes, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_key('app-menu-panel'), findsNothing);
      expect(changes, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('selection feedback precedes one committed value after close', (
    tester,
  ) async {
    final changes = <String>[];
    await _mount(tester, onChanged: changes.add);
    await tester.tap(_key('app-menu-trigger'));
    await tester.pumpAndSettle();
    await tester.tap(_key('app-menu-choice-frosted'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    expect(_key('app-menu-check-frosted'), findsOneWidget);
    expect(changes, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_key('app-menu-panel'), findsNothing);
    expect(changes, ['frosted']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'dynamic frames grow and reverse continuously around the same anchor',
    (tester) async {
      await _mount(tester);
      await tester.tap(_key('app-menu-trigger'));
      await tester.pump();
      final start = tester
          .widget<Transform>(_key('app-menu-transform'))
          .transform
          .storage
          .toList();
      await tester.pump(const Duration(milliseconds: 75));
      final mid = tester
          .widget<Transform>(_key('app-menu-transform'))
          .transform
          .storage
          .toList();
      expect(mid[0], greaterThan(start[0]));
      expect(mid[5], greaterThan(start[5]));
      expect(mid[5], lessThan(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      final reverse = tester
          .widget<Transform>(_key('app-menu-transform'))
          .transform
          .storage;
      expect(reverse[0], closeTo(mid[0], 0.00001));
      expect(reverse[5], closeTo(mid[5], 0.00001));
      await tester.pump(const Duration(milliseconds: 30));
      expect(
        tester
            .widget<Transform>(_key('app-menu-transform'))
            .transform
            .storage[5],
        lessThan(mid[5]),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('large RTL text wraps and keyboard preserves mutual exclusion', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final changes = <String>[];
    await _mount(
      tester,
      textScale: 2,
      direction: TextDirection.rtl,
      reducedMotion: true,
      onChanged: changes.add,
    );
    await tester.tap(_key('app-menu-trigger'));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(_key('app-menu-choice-liquid')).height,
      greaterThan(44),
    );
    expect(
      tester.getCenter(_key('app-menu-check-liquid')).dx,
      greaterThan(tester.getCenter(find.text('液态玻璃').last).dx),
    );
    expect(
      tester.getCenter(_key('app-menu-icon-liquid')).dx,
      lessThan(tester.getCenter(find.text('液态玻璃').last).dx),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(changes, ['frosted']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search retains spaces and commits the filtered result once', (
    tester,
  ) async {
    final changes = <String>[];
    await _mount(
      tester,
      searchable: true,
      onChanged: changes.add,
      items: const [
        AppDropdownItem('liquid', 'Liquid Glass'),
        AppDropdownItem(
          'deepseek',
          'DeepSeek Chat',
          subtitle: 'Long descriptive secondary text that can wrap',
        ),
        AppDropdownItem('solid', 'Solid'),
      ],
    );
    await tester.tap(_key('app-menu-trigger'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'DeepSeek Chat');
    await tester.pump();
    expect(_key('app-menu-choice-deepseek'), findsOneWidget);
    expect(_key('app-menu-choice-solid'), findsNothing);
    expect(changes, isEmpty);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(changes, ['deepseek']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'short menus use available height for large wrapped descriptions',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _mount(
        tester,
        textScale: 2,
        reducedMotion: true,
        items: const [
          AppDropdownItem(
            'liquid',
            '液态玻璃',
            subtitle: '半透明表面，带折射效果。',
            icon: Icons.water_drop_outlined,
          ),
          AppDropdownItem(
            'frosted',
            '磨砂玻璃',
            subtitle: '半透明表面，带背景模糊。',
            icon: Icons.blur_on,
          ),
          AppDropdownItem(
            'solid',
            '实心',
            subtitle: '不透明表面，无背景效果。',
            icon: Icons.square_outlined,
          ),
        ],
      );
      await tester.tap(_key('app-menu-trigger'));
      await tester.pumpAndSettle();
      final panel = tester.getRect(_key('app-menu-panel'));
      final lastRow = tester.getRect(_key('app-menu-choice-solid'));
      expect(panel.height, greaterThan(320));
      expect(lastRow.bottom, lessThanOrEqualTo(panel.bottom));
      expect(lastRow.top, greaterThanOrEqualTo(panel.top));
      expect(
        tester.getRect(find.text('不透明表面，无背景效果。')).bottom,
        lessThanOrEqualTo(panel.bottom),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'action portal can interrupt a close and report exactly one action',
    (tester) async {
      final selected = <String>[];
      await _mount(
        tester,
        child: ScaleMenuButton<String>(
          key: const ValueKey('action-trigger'),
          icon: Icons.more_horiz,
          items: const [
            OptionItem('copy', 'Copy', icon: Icons.copy),
            OptionItem(
              'delete',
              'Delete',
              danger: true,
              icon: Icons.delete_outline,
            ),
          ],
          onSelected: selected.add,
        ),
      );
      final trigger = _key('action-trigger');
      await tester.tap(trigger);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(const Offset(4, 4));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tapAt(tester.getCenter(trigger));
      await tester.pumpAndSettle();
      expect(_key('app-menu-panel'), findsOneWidget);
      expect(_key('app-menu-check-copy'), findsNothing);
      expect(selected, isEmpty);
      await tester.tap(_key('app-menu-choice-copy'));
      await tester.pumpAndSettle();
      expect(selected, ['copy']);
      expect(_key('app-menu-panel'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final dismissal in ['escape', 'outside tap']) {
    for (final activation in ['pointer', 'keyboard', 'semantics']) {
      testWidgets(
        'cancelled action portal ignores $activation during $dismissal close',
        (tester) async {
          final semantics = tester.ensureSemantics();
          try {
            final selected = <String>[];
            await _mount(
              tester,
              child: ScaleMenuButton<String>(
                key: const ValueKey('action-trigger'),
                icon: Icons.more_horiz,
                items: const [OptionItem('copy', 'Copy', icon: Icons.copy)],
                onSelected: selected.add,
              ),
            );
            final trigger = _key('action-trigger');
            await tester.tap(trigger);
            await tester.pumpAndSettle();
            if (dismissal == 'escape') {
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            } else {
              await tester.tapAt(const Offset(4, 4));
            }
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 20));
            expect(_key('app-menu-panel'), findsOneWidget);
            final action = _key('app-menu-choice-copy');
            switch (activation) {
              case 'pointer':
                await tester.tap(action);
              case 'keyboard':
                await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
                await tester.sendKeyEvent(LogicalKeyboardKey.enter);
              case 'semantics':
                final node = tester.getSemantics(action);
                node.owner!.performAction(node.id, SemanticsAction.tap);
            }
            await tester.pumpAndSettle();
            expect(selected, isEmpty);
            expect(_key('app-menu-panel'), findsNothing);

            await tester.tap(trigger);
            await tester.pumpAndSettle();
            await tester.tap(action);
            await tester.pumpAndSettle();
            expect(selected, ['copy']);
            expect(_key('app-menu-panel'), findsNothing);
            expect(tester.takeException(), isNull);
          } finally {
            semantics.dispose();
          }
        },
      );
    }
  }

  for (final brightness in Brightness.values) {
    for (final appearance in ['liquid', 'frosted', 'theme']) {
      testWidgets(
        '${brightness.name} $appearance menu film keeps readable composite contrast',
        (tester) async {
          await _mount(tester, brightness: brightness, appearance: appearance);
          await tester.tap(_key('app-menu-trigger'));
          await tester.pumpAndSettle();
          final panel = _key('app-menu-panel');
          final film = tester
              .widgetList<Material>(
                find.descendant(of: panel, matching: find.byType(Material)),
              )
              .firstWhere(
                (material) => material.color != null && material.color!.a > 0,
              )
              .color!;
          final label = Theme.of(tester.element(panel))
              .colorScheme
              .onSurfaceVariant;
          double contrast(Color a, Color b) {
            final x = a.computeLuminance();
            final y = b.computeLuminance();
            return (x > y ? x + 0.05 : y + 0.05) /
                (x > y ? y + 0.05 : x + 0.05);
          }

          final ratios = [
            for (final backdrop in [Colors.black, Colors.white])
              contrast(label, Color.alphaBlend(film, backdrop)),
          ];
          // ignore: avoid_print
          print(
            'Menu contrast ${brightness.name}/$appearance: film=${film.a.toStringAsFixed(3)}, black=${ratios[0].toStringAsFixed(2)}, white=${ratios[1].toStringAsFixed(2)}',
          );
          expect(
            ratios.every((ratio) => ratio >= 4.5),
            isTrue,
            reason: '$ratios',
          );
          if (appearance != 'theme') expect(film.a, lessThan(0.96));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'route flipped near the bottom keeps its touch corner fixed through opening',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const touch = Offset(300, 680);
      await _mount(
        tester,
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () {
              showAnimatedMenu<String>(
                context: context,
                position: touch,
                items: const [
                  AnimatedMenuEntry(value: 'copy', child: Text('Copy')),
                  AnimatedMenuEntry(value: 'paste', child: Text('Paste')),
                ],
              );
            },
            child: const Text('Actions'),
          ),
        ),
      );
      await tester.tap(find.text('Actions'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      final mid = tester.getBottomRight(_key('app-menu-panel'));
      await tester.pumpAndSettle();
      final end = tester.getBottomRight(_key('app-menu-panel'));
      expect((end - touch).distance, lessThan(0.01));
      expect((mid - end).distance, lessThan(0.01));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  for (final setting in ['highContrast', 'reduceMotion']) {
    testWidgets('$setting menu uses its static accessible surface', (
      tester,
    ) async {
      await _mount(
        tester,
        highContrast: setting == 'highContrast',
        reducedMotion: setting == 'reduceMotion',
      );
      await tester.tap(_key('app-menu-trigger'));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      expect(_key('app-menu-panel'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_key('app-menu-panel'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'route action menu shares anchored reveal and live glass without opacity ancestor',
    (tester) async {
      String? selected;
      await _mount(
        tester,
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected = await showAnimatedMenu<String>(
                context: context,
                position: const Offset(80, 150),
                items: const [
                  AnimatedMenuEntry(value: 'copy', child: Text('Copy')),
                  AnimatedMenuEntry(value: 'paste', child: Text('Paste')),
                ],
              );
            },
            child: const Text('Actions'),
          ),
        ),
      );
      await tester.tap(find.text('Actions'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(find.byType(AppMenuTransition), findsOneWidget);
      expect(find.byType(BackdropFilter), findsWidgets);
      final panel = _key('app-menu-panel');
      expect(
        find.ancestor(of: panel, matching: find.byType(FadeTransition)),
        findsNothing,
      );
      expect(
        find.ancestor(of: panel, matching: find.byType(Opacity)),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSize(_key('app-menu-action-copy')).height,
        greaterThanOrEqualTo(44),
      );
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();
      expect(selected, 'paste');
      expect(panel, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
