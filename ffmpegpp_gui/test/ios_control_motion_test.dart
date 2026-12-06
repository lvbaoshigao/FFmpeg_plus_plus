import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_control_style.dart';
import 'package:ffmpegpp_gui/theme/app_interaction_motion.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:ffmpegpp_gui/widgets/mobile_ui.dart';
import 'package:flutter/rendering.dart' show RenderOpacity;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _ControlState extends ChangeNotifier implements AppState {
  @override
  final config = AppConfig()..pillStyle = 'gray';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _host(
  Widget child, {
  required AppState state,
  ValueNotifier<bool>? reduced,
  TextDirection direction = TextDirection.ltr,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: AppTheme.light(),
    builder: (context, navigator) => ValueListenableBuilder<bool>(
      valueListenable: reduced ?? const AlwaysStoppedAnimation(false),
      builder: (context, value, _) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: value),
        child: Directionality(textDirection: direction, child: navigator!),
      ),
    ),
    home: Scaffold(body: Center(child: child)),
  ),
);

Rect _paintRect(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

double _searchForegroundOpacity(WidgetTester tester, String layer) => tester
    .renderObject<RenderOpacity>(
      find
          .descendant(
            of: find.byKey(ValueKey(layer), skipOffstage: false),
            matching: find.byType(Opacity, skipOffstage: false),
          )
          .first,
    )
    .opacity;

Future<void> _advance(WidgetTester tester, int milliseconds) async {
  await tester.pump();
  await tester.pump(Duration(milliseconds: milliseconds));
}

void main() {
  late _ControlState state;
  late FocusHighlightStrategy previousStrategy;
  setUp(() {
    state = _ControlState();
    debugIsMobilePlatformOverride = true;
    previousStrategy = FocusManager.instance.highlightStrategy;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTouch;
  });
  tearDown(() {
    state.dispose();
    debugIsMobilePlatformOverride = null;
    FocusManager.instance.highlightStrategy = previousStrategy;
  });

  testWidgets(
    'touch focus stays active while only keyboard focus paints a ring',
    (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        _host(
          AppControl(
            key: const ValueKey('focus_control'),
            focusNode: focus,
            onTap: () {},
            child: const SizedBox(width: 140, height: 44, child: Text('更多操作')),
          ),
          state: state,
        ),
      );
      focus.requestFocus();
      await tester.pump();
      final paint = find
          .descendant(
            of: find.descendant(
              of: find.byKey(const ValueKey('focus_control')),
              matching: find.byType(AppControlSurface),
            ),
            matching: find.byType(CustomPaint),
          )
          .first;
      bool hasRing() =>
          tester.widget<CustomPaint>(paint).foregroundPainter != null;
      expect(FocusManager.instance.highlightMode, FocusHighlightMode.touch);
      expect(focus.hasFocus, isTrue);
      expect(hasRing(), isFalse);
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      await tester.pump();
      expect(hasRing(), isTrue);
      expect(focus.hasFocus, isTrue);
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTouch;
      await tester.pump();
      expect(hasRing(), isFalse);
      expect(focus.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'native button shrinks its label while Material and activation stay native',
    (tester) async {
      var taps = 0;
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        _host(
          FilledButton(
            key: const ValueKey('native'),
            focusNode: focus,
            onPressed: () => taps++,
            child: const Text('开始转换', key: ValueKey('native_label')),
          ),
          state: state,
        ),
      );
      final label = find.byKey(const ValueKey('native_label'));
      final button = find.byKey(const ValueKey('native'));
      final material = find
          .descendant(of: button, matching: find.byType(Material))
          .first;
      final labelAtRest = _paintRect(tester, label);
      final faceAtRest = _paintRect(tester, material);
      final gesture = await tester.startGesture(tester.getCenter(button));
      await _advance(tester, 45);
      final intermediate = _paintRect(tester, label).width;
      expect(intermediate, lessThan(labelAtRest.width));
      expect(intermediate, greaterThan(labelAtRest.width * 0.96));
      expect(_paintRect(tester, material), faceAtRest);
      expect(taps, 0);
      await gesture.up();
      expect(taps, 1); // No waiting for the spring before activating.
      await _advance(tester, 220);
      expect(_paintRect(tester, label).width, greaterThan(labelAtRest.width));
      await tester.pump(const Duration(seconds: 1));
      expect(_paintRect(tester, label).width, closeTo(labelAtRest.width, 0.01));
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(taps, 2);
      expect(focus.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'button cancellation, disabled state and flat rows keep their contracts',
    (tester) async {
      var taps = 0;
      final reduced = ValueNotifier(false);
      addTearDown(reduced.dispose);
      await tester.pumpWidget(
        _host(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppControl(
                key: const ValueKey('custom'),
                appearance: AppControlAppearance.surface,
                onTap: () => taps++,
                child: const SizedBox(
                  width: 180,
                  height: 48,
                  key: ValueKey('custom_face'),
                ),
              ),
              AppControl(
                key: const ValueKey('flat'),
                onTap: () => taps++,
                child: const SizedBox(
                  width: 240,
                  height: 48,
                  child: Text('设置行', key: ValueKey('flat_label')),
                ),
              ),
              const FilledButton(
                onPressed: null,
                child: Text('不可用', key: ValueKey('disabled_label')),
              ),
            ],
          ),
          state: state,
          reduced: reduced,
        ),
      );
      final face = find.byKey(const ValueKey('custom_face'));
      final rest = _paintRect(tester, face);
      final gesture = await tester.startGesture(tester.getCenter(face));
      await _advance(tester, 40);
      expect(_paintRect(tester, face).width, lessThan(rest.width));
      await gesture.cancel();
      await _advance(tester, 170);
      expect(taps, 0);
      // Enabling reduce motion during release immediately restores identity.
      reduced.value = true;
      await tester.pump();
      expect(_paintRect(tester, face), rest);
      final second = await tester.startGesture(tester.getCenter(face));
      await _advance(tester, 50);
      expect(_paintRect(tester, face), rest);
      await second.up();
      expect(taps, 1);
      final flat = find.byKey(const ValueKey('flat_label'));
      final flatRest = _paintRect(tester, flat);
      reduced.value = false;
      await tester.pump();
      final flatPress = await tester.startGesture(tester.getCenter(flat));
      await _advance(tester, 120);
      expect(_paintRect(tester, flat), flatRest);
      await flatPress.cancel();
      final disabled = find.byKey(const ValueKey('disabled_label'));
      final disabledRest = _paintRect(tester, disabled);
      final disabledPress = await tester.startGesture(
        tester.getCenter(disabled),
      );
      await _advance(tester, 80);
      expect(_paintRect(tester, disabled), disabledRest);
      await disabledPress.up();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'floating action group scales its actual glass once and scroll cancels',
    (tester) async {
      var taps = 0;
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        _host(
          SizedBox(
            height: 300,
            child: ListView(
              controller: scroll,
              children: [
                MobileGlassPill(
                  key: const ValueKey('action_group'),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MobileGlassPillAction(
                        key: const ValueKey('action'),
                        icon: Icons.add,
                        color: Colors.black,
                        tooltip: '添加',
                        onTap: () => taps++,
                      ),
                      MobileGlassPillAction(
                        key: const ValueKey('neighbor'),
                        icon: Icons.folder,
                        color: Colors.black,
                        tooltip: '文件夹',
                        onTap: () {},
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 1200),
              ],
            ),
          ),
          state: state,
        ),
      );
      final action = find.byKey(const ValueKey('action'));
      final glyph = find
          .descendant(of: action, matching: find.byType(SizedBox))
          .last;
      final neighbor = find.byKey(const ValueKey('neighbor'));
      final initial = _paintRect(tester, glyph);
      final groupFinder = find.byKey(const ValueKey('action_group'));
      final glassFace = find
          .descendant(
            of: groupFinder,
            matching: find.byType(glass.GlassContainer),
          )
          .first;
      final group = _paintRect(tester, glassFace);
      final layoutSize = tester.getSize(groupFinder);
      final neighborInitial = _paintRect(tester, neighbor);
      final gesture = await tester.startGesture(tester.getCenter(action));
      await _advance(tester, 65);
      expect(_paintRect(tester, glyph).width, lessThan(initial.width * 0.98));
      expect(
        _paintRect(tester, neighbor).width,
        lessThan(neighborInitial.width),
      );
      final glassScale = _paintRect(tester, glassFace).width / group.width;
      expect(glassScale, lessThan(1));
      expect(
        _paintRect(tester, glyph).width / initial.width,
        closeTo(glassScale, 0.001),
      );
      expect(tester.getSize(groupFinder), layoutSize);
      await gesture.moveBy(const Offset(0, -100));
      await _advance(tester, 80);
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(seconds: 1));
      expect(taps, 0);
      expect(scroll.offset, greaterThan(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'single-action dock compresses its glass without adding activation',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _host(
          MobileGlassPill(
            key: const ValueKey('dock'),
            child: MobileGlassPillAction(
              key: const ValueKey('dock_action'),
              icon: Icons.smart_toy,
              color: Colors.black,
              tooltip: '模型',
              onTap: () => taps++,
            ),
          ),
          state: state,
        ),
      );
      final dock = find.byKey(const ValueKey('dock'));
      final action = find.byKey(const ValueKey('dock_action'));
      final glassFace = find
          .descendant(of: dock, matching: find.byType(glass.GlassContainer))
          .first;
      final glyph = find
          .descendant(of: action, matching: find.byType(SizedBox))
          .last;
      final shellAtRest = _paintRect(tester, glassFace).width;
      final glyphAtRest = _paintRect(tester, glyph).width;
      final layoutSize = tester.getSize(dock);
      final gesture = await tester.startGesture(tester.getCenter(action));
      await _advance(tester, 55);
      final ratio = _paintRect(tester, glassFace).width / shellAtRest;
      expect(ratio, inExclusiveRange(0.96, 1));
      expect(
        _paintRect(tester, glyph).width / glyphAtRest,
        closeTo(ratio, 0.001),
      );
      expect(tester.getSize(dock), layoutSize);
      await gesture.up();
      expect(taps, 1);
      await _advance(tester, 1000);
      expect(_paintRect(tester, glassFace).width, closeTo(shellAtRest, 0.01));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'disabled action and spacing never activate the shared glass group',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _host(
          MobileGlassPill(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                MobileGlassPillAction(
                  key: const ValueKey('enabled_action'),
                  icon: Icons.add,
                  color: Colors.black,
                  tooltip: '添加',
                  onTap: () => taps++,
                ),
                const SizedBox(
                  width: 32,
                  height: 44,
                  key: ValueKey('action_gap'),
                ),
                const MobileGlassPillAction(
                  key: ValueKey('disabled_action'),
                  icon: Icons.delete,
                  color: Colors.black,
                  tooltip: '删除',
                  onTap: null,
                ),
              ],
            ),
          ),
          state: state,
        ),
      );
      await tester.tapAt(
        tester.getCenter(find.byKey(const ValueKey('action_gap'))),
      );
      await _advance(tester, 110);
      await tester.tap(find.byKey(const ValueKey('disabled_action')));
      await _advance(tester, 110);
      expect(taps, 0);
      await tester.tap(find.byKey(const ValueKey('enabled_action')));
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('nested motion scales once and keeps keyboard focus alive', (
    tester,
  ) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    var pressed = false;
    late StateSetter rebuild;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return AppPressMotion(
              pressed: pressed,
              child: AppPressMotion(
                pressed: pressed,
                child: TextField(
                  focusNode: focus,
                  key: const ValueKey('draft'),
                ),
              ),
            );
          },
        ),
        state: state,
      ),
    );
    await tester.enterText(find.byKey(const ValueKey('draft')), '草稿');
    final field = tester.state<EditableTextState>(find.byType(EditableText));
    final width = _paintRect(tester, find.byType(EditableText)).width;
    rebuild(() => pressed = true);
    await _advance(tester, 100);
    expect(
      _paintRect(tester, find.byType(EditableText)).width,
      closeTo(width * 0.96, 0.01),
    );
    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      same(field),
    );
    expect(focus.hasFocus, isTrue);
    expect(field.widget.controller.text, '草稿');
  });

  for (final direction in TextDirection.values) {
    testWidgets(
      'segmented capsule retargets continuously in ${direction.name}',
      (tester) async {
        var selected = 0;
        var callbackCount = 0;
        final reduced = ValueNotifier(false);
        addTearDown(reduced.dispose);
        late StateSetter rebuild;
        await tester.pumpWidget(
          _host(
            StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return SizedBox(
                  width: 300,
                  child: MobileSegmentedPills(
                    margin: EdgeInsets.zero,
                    tabs: const [
                      MobilePillTab('视频'),
                      MobilePillTab('音频'),
                      MobilePillTab('图像'),
                    ],
                    selectedIndex: selected,
                    onSelected: (value) {
                      callbackCount++;
                      setState(() => selected = value);
                    },
                  ),
                );
              },
            ),
            state: state,
            reduced: reduced,
            direction: direction,
          ),
        );
        final indicator = find.byKey(
          const ValueKey('mobile_segmented_indicator'),
        );
        final start = _paintRect(tester, indicator).center.dx;
        await tester.tap(find.byKey(const ValueKey('mobile_segmented_tab_2')));
        expect(callbackCount, 1);
        await _advance(tester, 60);
        final middle = _paintRect(tester, indicator).center.dx;
        final destination = tester
            .getCenter(find.byKey(const ValueKey('mobile_segmented_tab_2')))
            .dx;
        expect(
          middle,
          inExclusiveRange(
            start < destination ? start : destination,
            start < destination ? destination : start,
          ),
        );
        final label = tester.widget<Text>(find.text('图像'));
        expect(
          label.style!.color,
          isNot(Theme.of(tester.element(indicator)).colorScheme.primary),
        );
        rebuild(() => selected = 1);
        await tester.pump();
        expect(_paintRect(tester, indicator).center.dx, closeTo(middle, 0.01));
        await tester.pump(const Duration(milliseconds: 45));
        final beforeReduce = _paintRect(tester, indicator).center.dx;
        reduced.value = true;
        await tester.pump();
        final settled = tester
            .getCenter(find.byKey(const ValueKey('mobile_segmented_tab_1')))
            .dx;
        expect(_paintRect(tester, indicator).center.dx, closeTo(settled, 0.01));
        expect(beforeReduce, isNot(closeTo(settled, 0.01)));
        rebuild(() => selected = 0);
        await tester.pump();
        expect(_paintRect(tester, indicator).center.dx, closeTo(start, 0.01));
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final direction in TextDirection.values) {
    testWidgets(
      'grouped search morph starts at its actual ${direction.name} action',
      (tester) async {
        var searching = false;
        await tester.pumpWidget(
          _host(
            StatefulBuilder(
              builder: (context, setState) {
                return SizedBox(
                  width: 360,
                  child: MobilePillTopBar(
                    title: const Text('项目'),
                    searching: searching,
                    collapseActions: false,
                    actions: [
                      MobileGlassPillAction(
                        key: const ValueKey('grouped_search'),
                        icon: Icons.search,
                        color: Colors.black,
                        tooltip: '搜索',
                        onTap: () => setState(() => searching = true),
                      ),
                      MobileGlassPillAction(
                        icon: Icons.folder,
                        color: Colors.black,
                        tooltip: '导入',
                        onTap: () {},
                      ),
                      MobileGlassPillAction(
                        icon: Icons.add,
                        color: Colors.black,
                        tooltip: '添加',
                        onTap: () {},
                      ),
                    ],
                    searchChild: MobileSearchPill(
                      hint: '搜索项目',
                      onClose: () => setState(() => searching = false),
                    ),
                  ),
                );
              },
            ),
            state: state,
            direction: direction,
          ),
        );
        final trigger = find.byKey(const ValueKey('grouped_search'));
        final triggerRect = _paintRect(tester, trigger);
        await tester.tap(trigger);
        await tester.pump();
        final surface = find.byKey(const ValueKey('mobile_search_surface'));
        expect(
          _paintRect(tester, surface).center.dx,
          closeTo(triggerRect.center.dx, 0.01),
        );
        expect(
          _paintRect(tester, surface).width,
          closeTo(triggerRect.width, 0.01),
        );
        await tester.pump(const Duration(milliseconds: 90));
        expect(
          _paintRect(tester, surface).width,
          greaterThan(triggerRect.width),
        );
        await tester.pump(const Duration(milliseconds: 700));
        expect(
          _searchForegroundOpacity(tester, 'mobile_search_collapsed_icon'),
          0,
        );
        expect(_searchForegroundOpacity(tester, 'mobile_search_content'), 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'search expands continuously and preserves draft focus through rapid toggles',
    (tester) async {
      var searching = false;
      final reduced = ValueNotifier(false);
      final triggerFocus = FocusNode();
      addTearDown(reduced.dispose);
      addTearDown(triggerFocus.dispose);
      late StateSetter rebuild;
      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      focusNode: triggerFocus,
                      onPressed: () {},
                      child: const Text('原焦点'),
                    ),
                    MobilePillTopBar(
                      title: const Text('设置'),
                      searching: searching,
                      actions: [
                        MobileGlassPillAction(
                          icon: Icons.search,
                          color: Colors.black,
                          tooltip: '搜索',
                          onTap: () => setState(() => searching = true),
                        ),
                      ],
                      searchChild: MobileSearchPill(
                        hint: '搜索设置',
                        onClose: () => setState(() => searching = false),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          state: state,
          reduced: reduced,
        ),
      );
      final surface = find.byKey(const ValueKey('mobile_search_surface'));
      expect(_paintRect(tester, surface).width, 44);
      triggerFocus.requestFocus();
      await tester.pump();
      expect(find.byType(EditableText), findsNothing);
      rebuild(() => searching = true);
      await tester.pump();
      expect(_searchForegroundOpacity(tester, 'mobile_search_content'), 0);
      expect(
        _searchForegroundOpacity(tester, 'mobile_search_collapsed_icon'),
        1,
      );
      await tester.pump(const Duration(milliseconds: 70));
      expect(
        _searchForegroundOpacity(tester, 'mobile_search_content'),
        inExclusiveRange(0, 1),
      );
      expect(
        _searchForegroundOpacity(tester, 'mobile_search_collapsed_icon'),
        inExclusiveRange(0, 1),
      );
      final middleWidth = _paintRect(tester, surface).width;
      expect(middleWidth, inExclusiveRange(44, 340));
      final input = tester.state<EditableTextState>(find.byType(EditableText));
      expect(input.widget.focusNode.hasFocus, isTrue);
      await tester.enterText(find.byType(TextField), '编码器');
      rebuild(() => searching = false);
      await tester.pump();
      final closingWidth = _paintRect(tester, surface).width;
      await tester.pump(const Duration(milliseconds: 50));
      rebuild(() => searching = true);
      await tester.pump();
      expect(
        _paintRect(tester, surface).width,
        lessThanOrEqualTo(closingWidth + 10),
      );
      await tester.pump(const Duration(milliseconds: 70));
      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(input),
      );
      expect(input.widget.controller.text, '编码器');
      expect(input.widget.focusNode.hasFocus, isTrue);
      reduced.value = true;
      await tester.pump();
      final expandedWidth = _paintRect(tester, surface).width;
      expect(expandedWidth, greaterThan(middleWidth));
      expect(
        _searchForegroundOpacity(tester, 'mobile_search_collapsed_icon'),
        0,
      );
      expect(_searchForegroundOpacity(tester, 'mobile_search_content'), 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(_paintRect(tester, surface).width, 44);
      expect(triggerFocus.hasFocus, isTrue);
      final hiddenInput = find.byType(EditableText, skipOffstage: false);
      expect(tester.state<EditableTextState>(hiddenInput), same(input));
      expect(input.widget.controller.text, '编码器');
      expect(input.widget.focusNode.hasFocus, isFalse);
      rebuild(() => searching = true);
      await tester.pump();
      await tester.pump();
      expect(_paintRect(tester, surface).width, expandedWidth);
      expect(input.widget.focusNode.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
