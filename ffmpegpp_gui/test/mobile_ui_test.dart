// 移动端统一设计语言冒烟测试：
// 主界面基准顶栏（MobilePillTopBar）/ 二级页顶栏（MobileSubPageTopBar）/
// 统一分段控件（MobileSegmentedPills）/ 搜索药丸（MobileSearchPill）
// 在折叠与展开两种状态下都能构建，且尺寸令牌与主界面基准一致。
import 'package:ffmpegpp_gui/pages/project_page.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/glass_panel.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:ffmpegpp_gui/widgets/mobile_top_bar.dart';
import 'package:ffmpegpp_gui/widgets/mobile_ui.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

// Match material_ui's own Tooltip, including explicitly labeled actions whose
// tooltip is excluded from semantics and cannot be found by the SDK finder.
Finder _tooltip(String message) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && widget.message == message,
  description: 'material_ui Tooltip with message $message',
);

Widget _harness(
  AppState state,
  Widget child, {
  double width = 412,
  bool disableAnimations = false,
  double textScale = 1,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: AppTheme.dark(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: disableAnimations,
        textScaler: TextScaler.linear(textScale),
      ),
      child: child!,
    ),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(width: width, child: child),
      ),
    ),
  ),
);

AppState _state() {
  final state = AppState();
  // 纯色样式：避开测试环境里的 GPU shader 路径
  state.updateConfig(
    (c) => c
      ..cardStyle = 'gray'
      ..pillStyle = 'gray'
      ..navStyle = 'gray',
  );
  return state;
}

/// 消化配置落盘的 400ms 防抖 Timer，避免「Pending timers」断言。
Future<void> _flush(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  group('ProjectPage compact actions', () {
    testWidgets(
      'should keep labeled actions reachable at 320dp and large text',
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final semantics = tester.ensureSemantics();
        try {
          final state = _state();
          state.updateConfig(
            (config) => config
              ..language = 'en'
              ..editMode = 0,
          );
          await tester.pumpWidget(
            _harness(
              state,
              const ProjectPage(),
              width: 320,
              textScale: 2,
              disableAnimations: true,
            ),
          );
          await tester.pumpAndSettle();
          final add = find.byKey(const ValueKey('project_add_files'));
          final actions = find.byKey(const ValueKey('project_actions'));
          expect(find.byType(MobilePillTopBar), findsOneWidget);
          expect(
            tester.getSemantics(add),
            isSemantics(label: 'Add File', isButton: true, hasTapAction: true),
          );
          for (final key in [
            'project_add_files',
            'project_import_config',
            'project_container',
          ]) {
            final rect = tester.getRect(find.byKey(ValueKey(key)));
            expect(rect.left, greaterThanOrEqualTo(8));
            expect(rect.right, lessThanOrEqualTo(312));
            expect(rect.height, greaterThanOrEqualTo(48));
            expect(rect.bottom, lessThan(720));
          }
          expect(tester.getSize(actions).height, greaterThan(48));
          expect(
            // SVG artwork uses FittedBox internally; action labels must keep
            // their text scale and remain outside a shrink-to-fit wrapper.
            find.ancestor(
              of: find.descendant(of: actions, matching: find.byType(Text)),
              matching: find.byType(FittedBox),
            ),
            findsNothing,
          );
          final addElement = tester.element(add);
          void expectPrimaryAction() {
            final scheme = Theme.of(tester.element(add)).colorScheme;
            final button = tester.widget<FilledButton>(add);
            final fill = button.style!.backgroundColor!.resolve({})!;
            expect(fill, scheme.primary);
            expect(fill.a, 1);
            expect(
              find.ancestor(of: add, matching: find.byType(GlassPanel)),
              findsNothing,
              reason: 'Labeled content actions do not add a glass panel',
            );
            expect(tester.element(add), same(addElement));
          }

          expectPrimaryAction();
          state.updateConfig((config) => config..pillStyle = 'theme');
          await tester.pumpAndSettle();
          expectPrimaryAction();
          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(const ValueKey('project_import_config')));
          await tester.pump();
          expect(
            find.text('Add files first, then import a config to apply'),
            findsOneWidget,
          );
          await tester.pump(const Duration(seconds: 3));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await _flush(tester);
          await tester.pumpWidget(const SizedBox.shrink());
          state.dispose();
        } finally {
          semantics.dispose();
        }
      },
    );
  });
  group('MobilePillTopBar', () {
    testWidgets(
      'should extend a circular search action left into a centered field',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final semantics = tester.ensureSemantics();
        try {
          final previousFocus = FocusNode(debugLabel: 'Previous control');
          final searchFocus = FocusNode(debugLabel: 'Search input');
          final controller = TextEditingController();
          addTearDown(previousFocus.dispose);
          addTearDown(searchFocus.dispose);
          addTearDown(controller.dispose);
          final state = _state();
          var searching = false;
          var closed = 0;
          await tester.pumpWidget(
            _harness(
              state,
              StatefulBuilder(
                builder: (context, setState) => Focus(
                  focusNode: previousFocus,
                  child: MobilePillTopBar(
                    title: const Text('Settings'),
                    actions: [
                      MobileGlassPillAction(
                        icon: Icons.search,
                        tooltip: 'search',
                        color: Colors.white,
                        onTap: () => setState(() => searching = true),
                      ),
                    ],
                    searching: searching,
                    searchChild: MobileSearchPill(
                      controller: controller,
                      focusNode: searchFocus,
                      hint: 'Search settings',
                      onClose: () => setState(() {
                        searching = false;
                        closed++;
                      }),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          previousFocus.requestFocus();
          await tester.pump();
          final surface = find.byKey(const ValueKey('mobile_search_surface'));
          final surfaceElement = tester.element(surface);
          final titleElement = tester.element(find.text('Settings'));
          final collapsed = tester.getRect(surface);
          expect(collapsed.size, const Size(44, 44));
          expect(tester.widget<MobileGlassPill>(surface).radius, 22);
          expect(find.byType(TextField), findsNothing);
          expect(
            // Verify the exposed named action, not the MergeSemantics wrapper.
            tester.getSemantics(find.bySemanticsLabel('search')),
            isSemantics(label: 'search', isButton: true, hasTapAction: true),
          );

          await tester.tap(_tooltip('search'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 80));
          final growing = tester.getRect(surface);
          expect(growing.left, lessThan(collapsed.left));
          expect(growing.width, greaterThan(collapsed.width));
          expect(growing.width, lessThan(MobileUi.searchPillWidth + 24));
          expect(growing.height, MobileUi.pillHeight);
          final titleFade = find.byKey(
            const ValueKey('mobile_top_bar_normal_fade'),
          );
          expect(
            tester.widget<MobileGlassFade>(titleFade).opacity,
            allOf(greaterThan(0), lessThan(1)),
          );
          // Keep the original pills mounted while their foreground fades.
          expect(
            find.descendant(
              of: titleFade,
              matching: find.byType(MobileGlassPill),
            ),
            findsOneWidget,
          );
          expect(tester.element(find.text('Settings')), same(titleElement));
          await tester.pumpAndSettle();

          final expanded = tester.getRect(surface);
          expect(expanded.width, MobileUi.searchPillWidth + 24);
          expect(expanded.height, MobileUi.pillHeight);
          expect(expanded.center.dx, closeTo(206, 0.01));
          expect(expanded.center.dy, collapsed.center.dy);
          expect(tester.element(surface), same(surfaceElement));
          expect(searchFocus.hasPrimaryFocus, isTrue);
          // Inspect the exposed semantics tree; excluded render objects can retain
          // a cached debugSemantics node while their widgets remain mounted.
          expect(find.semantics.byLabel('Settings'), findsNothing);
          await tester.enterText(find.byType(TextField), 'video');
          expect(controller.text, 'video');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(closed, 1);
          expect(find.byType(TextField), findsNothing);
          expect(tester.getRect(surface), collapsed);
          expect(previousFocus.hasPrimaryFocus, isTrue);

          await tester.tap(_tooltip('search'));
          await tester.pumpAndSettle();
          expect(controller.text, 'video');
          await tester.tap(find.byIcon(Icons.close));
          await tester.pumpAndSettle();
          expect(closed, 2);
          expect(searchFocus.hasFocus, isFalse);
          expect(tester.getRect(surface).size, const Size(44, 44));
          expect(tester.takeException(), isNull);
          await _flush(tester);
          await tester.pumpWidget(const SizedBox.shrink());
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets('should constrain the centered field and honor reduced motion', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = _state();
      Widget build(bool searching) => _harness(
        state,
        MobilePillTopBar(
          title: const Text('Settings'),
          actions: [
            MobileGlassPillAction(
              icon: Icons.search,
              tooltip: 'search',
              color: Colors.white,
              onTap: () {},
            ),
          ],
          searching: searching,
          searchChild: MobileSearchPill(
            hint: 'Search settings',
            width: 600,
            onClose: () {},
          ),
        ),
        width: 180,
        disableAnimations: true,
      );
      await tester.pumpWidget(build(false));
      await tester.pump();
      await tester.pumpWidget(build(true));
      await tester.pump();
      final surface = find.byKey(const ValueKey('mobile_search_surface'));
      final rect = tester.getRect(surface);
      expect(rect.width, 180 - MobileUi.barInsetH * 2);
      expect(rect.height, MobileUi.pillHeight);
      expect(rect.center.dx, closeTo(206, 0.01));
      expect(
        tester
            .widget<AnimatedPositioned>(
              find.byKey(const ValueKey('mobile_search_position')),
            )
            .duration,
        Duration.zero,
      );
      expect(
        tester
            .widget<ImplicitlyAnimatedWidget>(
              find.byKey(const ValueKey('mobile_top_bar_normal')),
            )
            .duration,
        Duration.zero,
      );
      // Check search-owned animations, not tooltip/theme animations below them.
      for (final key in [
        'mobile_search_collapsed_icon',
        'mobile_search_content',
      ]) {
        expect(
          tester.widget<AnimatedOpacity>(find.byKey(ValueKey(key))).duration,
          Duration.zero,
        );
      }
      expect(find.byType(TextField), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(build(false));
      await tester.pump();
      expect(tester.getRect(surface).size, const Size(44, 44));
      expect(find.byType(TextField), findsNothing);
      await _flush(tester);
    });
  });

  testWidgets('主界面基准顶栏：标题 + 动作药丸可构建且高度为 44', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final state = _state();
    await tester.pumpWidget(
      _harness(
        state,
        MobilePillTopBar(
          title: const Text('项目'),
          actions: [
            MobileGlassPillAction(
              icon: Icons.search,
              tooltip: 'search',
              color: Colors.white,
              onTap: () {},
            ),
            MobileGlassPillAction(
              icon: Icons.add,
              tooltip: 'add',
              color: Colors.white,
              bg: Colors.blue,
              onTap: () {},
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('项目'), findsOneWidget);
    expect(find.byIcon(Icons.search), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);

    // 标题药丸与操作药丸都是基准高度 44
    final pills = tester
        .widgetList<MobileGlassPill>(find.byType(MobileGlassPill))
        .toList();
    expect(pills.length, 2);
    for (final p in pills) {
      expect(p.height, MobileUi.pillHeight);
      expect(p.radius, MobileUi.pillRadius);
    }
    await _flush(tester);
  });

  testWidgets('主界面基准顶栏：搜索展开/收起可构建', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final state = _state();
    var closed = 0;
    Widget build(bool searching) => _harness(
      state,
      MobilePillTopBar(
        title: const Text('项目'),
        actions: [
          MobileGlassPillAction(
            icon: Icons.search,
            tooltip: 'search',
            color: Colors.white,
            onTap: () {},
          ),
        ],
        searching: searching,
        searchChild: MobileSearchPill(
          hint: '搜索',
          onChanged: (_) {},
          onClose: () => closed++,
        ),
      ),
    );

    await tester.pumpWidget(build(false));
    await tester.pumpAndSettle();
    // 折叠态：搜索输入框未挂载（与主界面一致，避免隐藏时误触发 autofocus）
    expect(find.byType(TextField), findsNothing);

    await tester.pumpWidget(build(true));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('搜索'), findsOneWidget);

    // 关闭按钮回调生效
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(closed, 1);
    await _flush(tester);
  });

  testWidgets('二级页顶栏：返回钮 + 标题左对齐 + 操作药丸', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final state = _state();
    var backed = 0;
    await tester.pumpWidget(
      _harness(
        state,
        MobileSubPageTopBar(
          title: const Text('日志'),
          onBack: () => backed++,
          actions: [
            MobileGlassPillAction(
              icon: Icons.copy,
              tooltip: 'copy',
              color: Colors.white,
              onTap: () {},
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('日志'), findsOneWidget);
    final back = _tooltip('Back').hitTestable();
    expect(back, findsOneWidget);
    expect(find.byIcon(Icons.chevron_left), findsOneWidget);
    expect(find.byIcon(Icons.copy), findsOneWidget);
    final actionPill = find
        .ancestor(
          of: find.byIcon(Icons.copy),
          matching: find.byType(MobileGlassPill),
        )
        .first;
    expect(tester.getSize(actionPill), const Size(44, 44));

    // 标题药丸在返回按钮右侧（标题在左，与主界面一致）
    final backX = tester.getCenter(back).dx;
    final titleX = tester.getCenter(find.text('日志')).dx;
    expect(titleX, greaterThan(backX));

    await tester.tap(back);
    await tester.pump();
    expect(backed, 1);
    await _flush(tester);
  });

  testWidgets('统一分段控件：等宽标签 + 选中切换回调', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final state = _state();
    var selected = 0;
    await tester.pumpWidget(
      _harness(
        state,
        MobileSegmentedPills(
          tabs: const [
            MobilePillTab('全部'),
            MobilePillTab('信息', icon: Icons.info_outline, badge: '3'),
            MobilePillTab('错误'),
          ],
          selectedIndex: selected,
          onSelected: (i) => selected = i,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('全部'), findsOneWidget);
    expect(find.text('信息'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);

    await tester.tap(find.text('错误'));
    await tester.pumpAndSettle();
    expect(selected, 2);
    await _flush(tester);
  });

  test('设计语言令牌与主界面基准一致', () {
    expect(MobileUi.pillHeight, 44);
    expect(MobileUi.pillRadius, 22);
    expect(MobileUi.titlePillPadH, 14);
    expect(MobileUi.actionsPillPadH, 6);
    expect(MobileUi.actionButtonSize, 44);
    expect(MobileUi.actionIconSize, 20);
    expect(MobileUi.pagePaddingH, 16);
    expect(MobileUi.subPagePaddingH, 16);
    expect(MobileUi.mainListPadding().left, MobileUi.pagePaddingH);
    expect(MobileUi.subListPadding().left, MobileUi.subPagePaddingH);
  });
}
