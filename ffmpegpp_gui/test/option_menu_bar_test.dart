import 'package:ffmpegpp_gui/theme/app_control_style.dart';
import 'package:ffmpegpp_gui/theme/mobile_visual_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_dropdown.dart';
import 'package:ffmpegpp_gui/widgets/option_menu_bar.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// OptionMenuBar / ScaleMenuButton 的键盘与浮层定位回归。
///
/// 背景（2026-10-27 审查）：这两个控件是本次替换 PopupMenuButton /
/// DropdownButtonFormField 的新实现，此前没有任何测试覆盖，于是
/// 「搜索框里打空格 = 静默选中第一条搜索结果」「浮层宽度大于触发钮时
/// 跑出屏幕右侧」「贴底的 ⋮ 菜单弹到屏幕外」这类问题只能靠用户反馈发现。
Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

List<OptionItem<String>> _items() => const [
  OptionItem('alpha', 'Alpha'),
  OptionItem('beta', 'Beta'),
  OptionItem('gamma', 'Gamma'),
];

void main() {
  group('dropdown sizing and menu hierarchy', () {
    Finder triggerInk() => find
        .descendant(
          of: find.byType(CompositedTransformTarget),
          matching: find.byType(InkWell),
        )
        .first;

    testWidgets(
      'compact numeric trigger hugs its value; form width stays expanded',
      (tester) async {
        Future<void> pump(bool expand) => tester.pumpWidget(
          _host(
            SizedBox(
              width: 104,
              child: OptionMenuBar<int>(
                value: 1,
                expand: expand,
                triggerHeight: 34,
                items: [for (var i = 1; i <= 8; i++) OptionItem(i, '$i')],
                onChanged: (_) {},
              ),
            ),
          ),
        );
        await pump(true);
        expect(tester.getSize(triggerInk()).width, 104);
        await pump(false);
        final triggerRect = tester.getRect(triggerInk());
        final slotRect = tester.getRect(find.byType(OptionMenuBar<int>));
        expect(triggerRect.width, lessThan(72));
        expect(triggerRect.height, 34);
        expect(triggerRect.right, slotRect.right);
        await tester.tap(find.text('1'));
        await tester.pumpAndSettle();
        expect(tester.getSize(find.byType(ListView)).width, lessThan(104));
        final rows = tester.widgetList<AppControl>(
          find.descendant(
            of: find.byType(ListView),
            matching: find.byType(AppControl),
          ),
        );
        expect(rows, isNotEmpty);
        expect(
          rows.every((row) => row.appearance == AppControlAppearance.flat),
          isTrue,
        );
        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await tester.pumpAndSettle();
        expect(find.text('8').hitTestable(), findsOneWidget);
        final list = tester.getRect(find.byType(ListView));
        final last = tester.getRect(find.text('8'));
        expect(last.top, greaterThanOrEqualTo(list.top));
        expect(last.bottom, lessThanOrEqualTo(list.bottom));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'menus align to logical start and action end in both directions',
      (tester) async {
        for (final direction in TextDirection.values) {
          for (final actionMenu in [false, true]) {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpWidget(
              MaterialApp(
                builder: (context, child) =>
                    Directionality(textDirection: direction, child: child!),
                home: Scaffold(
                  body: Center(
                    child: actionMenu
                        ? ScaleMenuButton<String>(
                            icon: Icons.more_vert,
                            items: _items(),
                            onSelected: (_) {},
                          )
                        : SizedBox(
                            width: 195,
                            child: OptionMenuBar<String>(
                              value: 'alpha',
                              expand: false,
                              items: _items(),
                              onChanged: (_) {},
                            ),
                          ),
                  ),
                ),
              ),
            );
            final trigger = tester.getRect(triggerInk());
            await tester.tap(
              actionMenu ? find.byIcon(Icons.more_vert) : find.text('Alpha'),
            );
            await tester.pumpAndSettle();
            final panel = tester.getRect(find.byType(ListView));
            final alignRight = actionMenu == (direction == TextDirection.ltr);
            expect(
              alignRight ? panel.right : panel.left,
              closeTo(alignRight ? trigger.right : trigger.left, 0.01),
            );
            expect(tester.takeException(), isNull);
          }
        }
      },
    );

    testWidgets('compact trigger works in an unbounded toolbar row', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              OptionMenuBar<int>(
                value: 1,
                expand: false,
                items: const [OptionItem(1, '1'), OptionItem(2, '2')],
                onChanged: (_) {},
              ),
              const Text('Tasks'),
            ],
          ),
        ),
      );
      expect(tester.getSize(triggerInk()).width, lessThan(72));
      await tester.tap(find.text('1'));
      await tester.pumpAndSettle();
      expect(find.text('2').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets(
        'compact appearance selector and full menu fit at text scale $scale',
        (tester) async {
          tester.view.physicalSize = const Size(360, 700);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          for (final direction in TextDirection.values) {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpWidget(
              MaterialApp(
                builder: (context, child) => Directionality(
                  textDirection: direction,
                  child: MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!,
                  ),
                ),
                home: Scaffold(
                  body: Align(
                    alignment: direction == TextDirection.ltr
                        ? Alignment.bottomRight
                        : Alignment.bottomLeft,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: SizedBox(
                        width: 195,
                        child: OptionMenuBar<String>(
                          value: 'liquid',
                          expand: false,
                          triggerHeight: 36,
                          triggerMaxLines: 2,
                          items: const [
                            OptionItem('liquid', '液态玻璃'),
                            OptionItem(
                              'theme',
                              '跟随主题（不透明）',
                              icon: Icons.palette_outlined,
                            ),
                            OptionItem(
                              'glass',
                              'Theme-tinted frosted glass',
                              subtitle: 'A longer semantic description',
                            ),
                          ],
                          onChanged: (_) {},
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            final inkRect = tester.getRect(triggerInk());
            expect(inkRect.width, lessThan(195));
            final text = tester.renderObject<RenderParagraph>(
              find.text('液态玻璃'),
            );
            expect(text.didExceedMaxLines, isFalse);
            if (scale == 1) expect(inkRect.height, 36);
            await tester.tap(find.text('液态玻璃'));
            await tester.pumpAndSettle();
            final panel = tester.getRect(find.byType(ListView));
            expect(panel.left, greaterThanOrEqualTo(12));
            expect(panel.right, lessThanOrEqualTo(348));
            expect(panel.bottom, lessThanOrEqualTo(inkRect.top));
            final longText = tester.renderObject<RenderParagraph>(
              find.text('跟随主题（不透明）'),
            );
            expect(longText.didExceedMaxLines, isFalse);
            expect(tester.takeException(), isNull);
          }
        },
      );
    }

    testWidgets(
      'measured menu grows for text overrides without clipping the final keyboard choice',
      (tester) async {
        tester.view.physicalSize = const Size(340, 430);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var scale = 1.0;
        late StateSetter refresh;
        int? picked;
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                refresh = setState;
                return MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                    boldText: true,
                  ),
                  child: Scaffold(
                    body: Align(
                      alignment: Alignment.topRight,
                      child: SizedBox(
                        width: 84,
                        child: OptionMenuBar<int>(
                          value: 0,
                          expand: false,
                          items: [
                            for (var i = 0; i < 24; i++)
                              OptionItem(i, 'Choice $i'),
                          ],
                          onChanged: (value) => picked = value,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.tap(find.text('Choice 0'));
        await tester.pumpAndSettle();
        final originalWidth = tester.getSize(find.byType(ListView)).width;
        refresh(() => scale = 2);
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(ListView)).width,
          greaterThan(originalWidth),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(find.text('Choice 23').hitTestable(), findsOneWidget);
        final last = tester.getRect(find.text('Choice 23'));
        final list = tester.getRect(find.byType(ListView));
        expect(last.top, greaterThanOrEqualTo(list.top));
        expect(last.bottom, lessThanOrEqualTo(list.bottom));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(picked, 23);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('menu animation lifecycle', () {
    for (final actionMenu in [false, true]) {
      final kind = actionMenu ? 'action menu' : 'dropdown';

      Finder trigger() =>
          actionMenu ? find.byIcon(Icons.more_vert) : find.text('Alpha').first;

      void activate(WidgetTester tester) {
        tester
            .widget<InkWell>(
              find
                  .ancestor(of: trigger(), matching: find.byType(InkWell))
                  .first,
            )
            .onTap!();
      }

      testWidgets('$kind commits selection after the closing frame', (
        tester,
      ) async {
        var value = 'alpha';
        var items = _items();
        final picked = <String>[];
        await tester.pumpWidget(
          _host(
            StatefulBuilder(
              builder: (context, setState) {
                void select(String next) => setState(() {
                  picked.add(next);
                  value = next;
                  items = [OptionItem(next, 'Updated selection')];
                });
                return actionMenu
                    ? ScaleMenuButton<String>(
                        key: ValueKey(value),
                        icon: Icons.more_vert,
                        items: items,
                        onSelected: select,
                      )
                    : SizedBox(
                        width: 220,
                        child: OptionMenuBar<String>(
                          key: ValueKey(value),
                          value: value,
                          items: items,
                          onChanged: select,
                        ),
                      );
              },
            ),
          ),
        );
        activate(tester);
        await tester.pumpAndSettle();
        final menu = actionMenu
            ? find.byType(ScaleMenuButton<String>)
            : find.byType(OptionMenuBar<String>);
        final originalState = tester.state(menu);
        await tester.tap(find.text('Beta'));
        await tester.pump();
        expect(picked, isEmpty);
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.text('Gamma'), findsOneWidget);
        expect(originalState.mounted, isTrue);
        final scale = tester
            .widget<ScaleTransition>(
              find
                  .ancestor(
                    of: find.text('Gamma'),
                    matching: find.byType(ScaleTransition),
                  )
                  .first,
            )
            .scale
            .value;
        expect(scale, allOf(greaterThan(0.97), lessThan(1)));
        await tester.pump(const Duration(milliseconds: 79));
        expect(picked, isEmpty);
        expect(find.text('Gamma'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 1));
        expect(picked, ['beta']);
        expect(find.text('Gamma'), findsNothing);
        expect(originalState.mounted, isFalse);
        expect(tester.state(menu), isNot(same(originalState)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('$kind rapid reopen cannot truncate the next close', (
        tester,
      ) async {
        await tester.pumpWidget(
          _host(
            actionMenu
                ? ScaleMenuButton<String>(
                    icon: Icons.more_vert,
                    items: _items(),
                    onSelected: (_) {},
                  )
                : SizedBox(
                    width: 220,
                    child: OptionMenuBar<String>(
                      value: 'alpha',
                      items: _items(),
                      onChanged: (_) {},
                    ),
                  ),
          ),
        );
        activate(tester);
        await tester.pumpAndSettle();
        activate(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        double scale() => tester
            .widget<ScaleTransition>(
              find
                  .ancestor(
                    of: find.text('Gamma'),
                    matching: find.byType(ScaleTransition),
                  )
                  .first,
            )
            .scale
            .value;
        final closingScale = scale();
        activate(tester);
        await tester.pump();
        expect(scale(), closeTo(closingScale, 0.00001));
        await tester.pump(const Duration(milliseconds: 100));
        activate(tester);
        await tester.pump();
        // The old implementation's first 200ms timer fires during this close.
        await tester.pump(const Duration(milliseconds: 70));
        expect(find.text('Gamma'), findsOneWidget);
        expect(scale(), allOf(greaterThan(0.97), lessThan(1)));
        await tester.pump(const Duration(milliseconds: 90));
        expect(find.text('Gamma'), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$kind can disable animations while a selection is closing', (
        tester,
      ) async {
        var reduced = false;
        var value = 'alpha';
        late StateSetter refresh;
        final picked = <String>[];
        await tester.pumpWidget(
          _host(
            StatefulBuilder(
              builder: (context, setState) {
                refresh = setState;
                void select(String next) => setState(() {
                  value = next;
                  picked.add(next);
                });
                return MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(disableAnimations: reduced),
                  child: actionMenu
                      ? ScaleMenuButton<String>(
                          key: ValueKey(value),
                          icon: Icons.more_vert,
                          items: _items(),
                          onSelected: select,
                        )
                      : SizedBox(
                          width: 220,
                          child: OptionMenuBar<String>(
                            key: ValueKey(value),
                            value: value,
                            items: _items(),
                            onChanged: select,
                          ),
                        ),
                );
              },
            ),
          ),
        );
        activate(tester);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Beta'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(picked, isEmpty);
        refresh(() => reduced = true);
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(picked, ['beta']);
        await tester.pumpAndSettle();
        expect(picked, ['beta']);
        expect(find.text('Gamma'), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$kind ignores a queued close after reduced-motion reopen', (
        tester,
      ) async {
        var reduced = false;
        late StateSetter refresh;
        await tester.pumpWidget(
          _host(
            StatefulBuilder(
              builder: (context, setState) {
                refresh = setState;
                return MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(disableAnimations: reduced),
                  child: actionMenu
                      ? ScaleMenuButton<String>(
                          icon: Icons.more_vert,
                          items: _items(),
                          onSelected: (_) {},
                        )
                      : SizedBox(
                          width: 220,
                          child: OptionMenuBar<String>(
                            value: 'alpha',
                            items: _items(),
                            onChanged: (_) {},
                          ),
                        ),
                );
              },
            ),
          ),
        );
        activate(tester);
        await tester.pumpAndSettle();
        activate(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));

        // Run before the close completion queued by didChangeDependencies.
        WidgetsBinding.instance.addPostFrameCallback((_) => activate(tester));
        refresh(() => reduced = true);
        await tester.pump();
        await tester.pump();
        expect(find.text('Gamma'), findsOneWidget);
        expect(tester.takeException(), isNull);

        activate(tester);
        await tester.pump();
        expect(find.text('Gamma'), findsNothing);
      });

      testWidgets('$kind reduced motion commits without waiting for a timer', (
        tester,
      ) async {
        final picked = <String>[];
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: Scaffold(
              body: Center(
                child: actionMenu
                    ? ScaleMenuButton<String>(
                        icon: Icons.more_vert,
                        items: _items(),
                        onSelected: picked.add,
                      )
                    : SizedBox(
                        width: 220,
                        child: OptionMenuBar<String>(
                          value: 'alpha',
                          items: _items(),
                          onChanged: picked.add,
                        ),
                      ),
              ),
            ),
          ),
        );
        activate(tester);
        await tester.pump();
        await tester.tap(find.text('Beta'));
        expect(picked, ['beta']);
        await tester.pump();
        expect(find.text('Gamma'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('updated options clear an obsolete keyboard highlight', (
      tester,
    ) async {
      var items = _items();
      late StateSetter refresh;
      final picked = <String>[];
      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, setState) {
              refresh = setState;
              return SizedBox(
                width: 220,
                child: OptionMenuBar<String>(
                  value: 'alpha',
                  items: items,
                  onChanged: picked.add,
                ),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      refresh(
        () => items = const [
          OptionItem('alpha', 'Alpha'),
          OptionItem('gamma', 'Gamma'),
        ],
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        picked,
        isEmpty,
        reason:
            'Enter should keep Alpha, not select the replacement at the old index',
      );
      expect(find.text('Gamma'), findsNothing);
    });
  });

  group('OptionMenuBar long lists', () {
    testWidgets(
      'should keep the active search field when keyboard reduces height',
      (tester) async {
        tester.view.physicalSize = const Size(400, 600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          _host(
            SizedBox(
              width: 230,
              child: OptionMenuBar<int>(
                value: 179,
                searchable: true,
                items: List.generate(180, (i) => OptionItem(i, 'Model $i')),
                onChanged: (_) {},
              ),
            ),
          ),
        );
        await tester.tap(find.text('Model 179'));
        await tester.pumpAndSettle();
        final field = tester.state(find.byType(TextField));
        tester.view.viewInsets = const FakeViewPadding(bottom: 270);
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(TextField)), same(field));
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        await tester.enterText(find.byType(TextField), 'Model 17');
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      'should preserve scroll when parent recreates equivalent options',
      (tester) async {
        late StateSetter refresh;
        await tester.pumpWidget(
          _host(
            StatefulBuilder(
              builder: (context, setState) {
                refresh = setState;
                return SizedBox(
                  width: 240,
                  child: OptionMenuBar<int>(
                    value: 0,
                    items: List.generate(180, (i) => OptionItem(i, 'Model $i')),
                    onChanged: (_) {},
                  ),
                );
              },
            ),
          ),
        );
        await tester.tap(find.text('Model 0'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -620));
        await tester.pumpAndSettle();
        final state = tester.state<ScrollableState>(
          find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        );
        final offset = state.position.pixels;
        expect(offset, greaterThan(400));
        refresh(() {});
        await tester.pumpAndSettle();
        expect(state.position.pixels, closeTo(offset, 0.5));
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets('should build visible options lazily', (tester) async {
      final items = List.generate(300, (i) => OptionItem(i, 'Model $i'));
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 240,
            child: OptionMenuBar<int>(
              value: 0,
              items: items,
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.tap(find.text('Model 0'));
      await tester.pumpAndSettle();
      final mountedRows = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(InkWell),
      );
      expect(mountedRows.evaluate().length, lessThan(30));
      expect(find.text('Model 299'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('should reveal a selected option outside the lazy viewport', (
      tester,
    ) async {
      final items = List.generate(
        180,
        (i) => OptionItem(
          i,
          i < 30
              ? 'Model $i'
              : 'Model $i extended context and reasoning capabilities '
                    'with a full multi-line provider identifier',
          groupLabel: i % 12 == 0 ? 'Provider $i' : null,
        ),
      );
      final selectedName = items.last.label;
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 240,
            child: OptionMenuBar<int>(
              value: 179,
              items: items,
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.tap(find.text(selectedName));
      await tester.pumpAndSettle();
      final selected = find.descendant(
        of: find.byType(ListView),
        matching: find.text(selectedName),
      );
      expect(selected.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('should wrap the full model ID with large system text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const id = 'organization/reasoning-model-preview-2026-extended-context';
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(
                  textScaler: const TextScaler.linear(1.7),
                  boldText: true,
                )
                .applyTextStyleOverrides(
                  lineHeightScaleFactorOverride: 1.6,
                  letterSpacingOverride: 1.0,
                  wordSpacingOverride: null,
                  paragraphSpacingOverride: null,
                ),
            child: child!,
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 220,
                child: OptionMenuBar<String>(
                  value: id,
                  menuWidth: 320,
                  itemLabelMaxLines: null,
                  items: const [OptionItem(id, id, groupLabel: 'Organization')],
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text(id));
      await tester.pumpAndSettle();
      final name = find.descendant(
        of: find.byType(ListView),
        matching: find.text(id),
      );
      final paragraph = tester.renderObject<RenderParagraph>(name);
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(tester.getSize(name).height, greaterThan(35));
      expect(tester.takeException(), isNull);
    });

    testWidgets('should scroll keyboard action highlights to lazy rows', (
      tester,
    ) async {
      int? selected;
      await tester.pumpWidget(
        _host(
          ScaleMenuButton<int>(
            icon: Icons.more_vert,
            items: List.generate(120, (i) => OptionItem(i, 'Action $i')),
            onSelected: (value) => selected = value,
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(find.text('Action 119').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected, 119);
      expect(tester.takeException(), isNull);
    });
  });
  testWidgets('动作菜单安全区与键盘变化不越界且极小高度可滚动', (tester) async {
    tester.view.physicalSize = const Size(400, 360);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 20, bottom: 24);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: Center(
            child: ScaleMenuButton<String>(
              icon: Icons.more_vert,
              items: List.generate(
                30,
                (i) => OptionItem('item$i', 'Action $i'),
              ),
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    Rect panelRect() => tester.getRect(find.byType(ClipRRect).last);
    expect(tester.takeException(), isNull);
    expect(panelRect().top, greaterThanOrEqualTo(20));
    expect(panelRect().bottom, lessThanOrEqualTo(336));
    tester.view.viewInsets = const FakeViewPadding(bottom: 210);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(panelRect().top, greaterThanOrEqualTo(20));
    expect(panelRect().bottom, lessThanOrEqualTo(150));
    tester.view.viewInsets = const FakeViewPadding(bottom: 310);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(panelRect().bottom, lessThanOrEqualTo(50));
  });

  testWidgets('搜索浮层按安全区和键盘变化重算可用高度', (tester) async {
    tester.view.physicalSize = const Size(400, 360);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 20, bottom: 24);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: Align(
            alignment: Alignment.center,
            child: SizedBox(
              width: 180,
              child: OptionMenuBar<String>(
                value: 'item0',
                searchable: true,
                items: List.generate(
                  30,
                  (i) => OptionItem('item$i', 'Item $i'),
                ),
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Item 0'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    Rect panelRect() => tester.getRect(
      find
          .ancestor(
            of: find.byType(TextField),
            matching: find.byType(ClipRRect),
          )
          .first,
    );
    var rect = panelRect();
    expect(rect.top, greaterThanOrEqualTo(20));
    expect(rect.bottom, lessThanOrEqualTo(336));
    tester.view.viewInsets = const FakeViewPadding(bottom: 210);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    rect = panelRect();
    expect(rect.top, greaterThanOrEqualTo(20));
    expect(rect.bottom, lessThanOrEqualTo(150));
    await tester.enterText(find.byType(TextField), 'no match');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('极小可用空间下搜索header与空状态可滚动而不overflow', (tester) async {
    tester.view.physicalSize = const Size(400, 120);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 180,
          child: OptionMenuBar<String>(
            value: 'alpha',
            searchable: true,
            items: _items(),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byType(TextField), 'no match');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final rect = tester.getRect(
      find
          .ancestor(
            of: find.byType(TextField),
            matching: find.byType(ClipRRect),
          )
          .first,
    );
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(120));
  });
  testWidgets('搜索框里按空格不会选中条目（面板不能抢走搜索框的按键）', (tester) async {
    final picked = <String>[];
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 200,
          child: OptionMenuBar<String>(
            value: 'gamma',
            searchable: true,
            menuWidth: 260,
            items: _items(),
            onChanged: picked.add,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Gamma'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    expect(picked, isEmpty, reason: '空格属于搜索词，不能触发选中');
    expect(find.byType(TextField), findsOneWidget, reason: '菜单不应被空格收起');
  });

  testWidgets('自动搜索下拉直接回车保留当前项，方向键仍可更改', (tester) async {
    final picked = <int>[];
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 200,
          child: AppDropdown<int>(
            value: 8,
            items: [for (var i = 0; i < 10; i++) AppDropdownItem(i, 'Item $i')],
            onChanged: picked.add,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Item 8'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(picked, isEmpty, reason: '空搜索没有导航时应保留当前值且不重复上报');
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Item 8'), findsOneWidget);

    await tester.tap(find.text('Item 8'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(picked, [9], reason: '显式方向键高亮仍应覆盖当前项');
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索过滤后回车只选中过滤结果里的那一项', (tester) async {
    final picked = <String>[];
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 200,
          child: OptionMenuBar<String>(
            value: 'alpha',
            searchable: true,
            menuWidth: 260,
            items: _items(),
            onChanged: picked.add,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'be');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    // 只触发一次，且是过滤后的 Beta —— 不是「清空过滤后的首项 Alpha」
    expect(picked, ['beta']);
  });

  testWidgets('浮层比触发钮宽时不会跑出屏幕右侧', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.only(top: 80, right: 16),
              child: SizedBox(
                width: 156,
                child: OptionMenuBar<String>(
                  value: 'gamma',
                  menuWidth: 260,
                  items: _items(),
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Gamma'));
    await tester.pumpAndSettle();

    final panel = find
        .ancestor(of: find.text('Alpha'), matching: find.byType(Material))
        .first;
    expect(tester.getRect(panel).right, lessThanOrEqualTo(412.0));
  });

  testWidgets('⋮ 菜单支持键盘：↑↓ 移动高亮、Enter 选中、Esc 关闭', (tester) async {
    final picked = <String>[];
    await tester.pumpWidget(
      _host(
        ScaleMenuButton<String>(
          icon: Icons.more_vert,
          items: const [
            OptionItem('use', '设为当前模型'),
            OptionItem('delete', '删除模型', danger: true),
          ],
          onSelected: picked.add,
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    expect(find.text('设为当前模型'), findsOneWidget);

    // 打开时不高亮任何项（不「框住」第一项）；首次 ↓ 显示高亮并落在
    // 第一项，再次 ↓ 移到第二项，Enter 选中。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(picked, ['delete']);

    // Esc 关闭且不选中（替换掉 PopupMenuButton 后不能丢这个能力）。
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('设为当前模型'), findsNothing);
    expect(picked, ['delete']);
  });

  testWidgets('触发钮贴着屏幕底部时菜单向上弹出', (tester) async {
    tester.view.physicalSize = const Size(412, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: ScaleMenuButton<String>(
                icon: Icons.more_vert,
                menuWidth: 230,
                items: const [
                  OptionItem('use', '设为当前模型'),
                  OptionItem('delete', '删除模型', danger: true),
                ],
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();

    final panel = find
        .ancestor(of: find.text('删除模型'), matching: find.byType(Material))
        .first;
    expect(tester.getRect(panel).bottom, lessThanOrEqualTo(700.0));
  });

  group('OptionMenuBar row radius', () {
    Future<void> openMenu(WidgetTester tester, {bool miuix = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: miuix
              ? ThemeData(extensions: const [MobileVisualTheme(enabled: true)])
              : null,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: OptionMenuBar<String>(
                  value: 'alpha',
                  items: _items(),
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      // 触发钮文字 Alpha 在 Overlay 之前的树中，first 即为触发按钮。
      await tester.tap(find.text('Alpha').first);
      await tester.pumpAndSettle();
    }

    // 「Beta」只出现在展开的浮层列表里，其最近的 InkWell 即行的水波/高亮宿主。
    Finder rowInk() => find
        .ancestor(of: find.text('Beta'), matching: find.byType(InkWell))
        .first;

    testWidgets('row ink and highlight share the default menu radius', (
      tester,
    ) async {
      await openMenu(tester);
      final ink = tester.widget<InkWell>(rowInk());
      final box = tester.widget<Container>(
        find.descendant(of: rowInk(), matching: find.byType(Container)).first,
      );
      expect(ink.borderRadius, BorderRadius.circular(12));
      expect(
        (box.decoration! as BoxDecoration).borderRadius,
        BorderRadius.circular(12),
      );
    });

    testWidgets('row ink and highlight follow the miuix menu radius', (
      tester,
    ) async {
      await openMenu(tester, miuix: true);
      final ink = tester.widget<InkWell>(rowInk());
      final box = tester.widget<Container>(
        find.descendant(of: rowInk(), matching: find.byType(Container)).first,
      );
      expect(ink.borderRadius, BorderRadius.circular(20));
      expect(
        (box.decoration! as BoxDecoration).borderRadius,
        BorderRadius.circular(20),
      );
    });
  });
}
