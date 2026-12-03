import 'dart:ui' show SemanticsActionEvent, Tristate;

import 'package:ffmpegpp_gui/theme/app_motion.dart';
import 'package:ffmpegpp_gui/theme/app_motion_binding.dart';
import 'package:ffmpegpp_gui/widgets/app_switch.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _SwitchTestBinding extends AutomatedTestWidgetsFlutterBinding
    with AppMotionBinding {}

void main() {
  final binding = _SwitchTestBinding();

  tearDown(() {
    binding.appAnimationsDisabled = false;
    binding.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });

  for (final brightness in Brightness.values) {
    for (final seed in [Colors.blue, Colors.deepOrange]) {
      test('theme resolves lighting and states for $brightness / $seed', () {
        final scheme = ColorScheme.fromSeed(
          seedColor: seed,
          brightness: brightness,
        );
        final theme = appSwitchThemeFor(scheme);
        const off = <WidgetState>{};
        const on = {WidgetState.selected};
        const disabled = {WidgetState.disabled};
        const disabledOn = {WidgetState.disabled, WidgetState.selected};
        final track = theme.trackColor!;
        final inactive = track.resolve(off)!;
        final active = track.resolve(on)!;
        final thumb = theme.thumbIcon!.resolve(off)!;
        final disabledThumb = theme.thumbIcon!.resolve(disabled)!;

        expect(active, scheme.primary);
        expect(inactive, isNot(active));
        expect(inactive.a, 1);
        expect(track.resolve(disabled), isNot(inactive));
        expect(track.resolve(disabledOn), isNot(active));
        expect(track.resolve(disabledOn), isNot(track.resolve(disabled)));
        expect(thumb.icon, Icons.circle);
        expect(thumb.size, theme.thumbIcon!.resolve(on)!.size);
        expect(thumb.color!.computeLuminance(), greaterThan(0.60));
        expect(thumb.shadows, hasLength(2));
        expect(thumb.shadows![0].offset.dx, greaterThan(0));
        expect(thumb.shadows![0].offset.dy, greaterThan(0));
        expect(thumb.shadows![1].offset.dx, lessThan(0));
        expect(thumb.shadows![1].offset.dy, lessThan(0));
        expect(
          disabledThumb.shadows![0].color.a,
          lessThan(thumb.shadows![0].color.a),
        );
        expect(disabledThumb.color, isNot(thumb.color));
        expect(
          theme.trackOutlineWidth!.resolve({WidgetState.focused})!,
          greaterThan(theme.trackOutlineWidth!.resolve(off)!),
        );
        expect(
          theme.trackOutlineColor!.resolve({WidgetState.focused}),
          scheme.primary,
        );
        for (final state in [
          WidgetState.focused,
          WidgetState.hovered,
          WidgetState.pressed,
        ]) {
          expect(theme.overlayColor!.resolve({state})!.a, greaterThan(0));
          expect(
            theme.overlayColor!.resolve({WidgetState.disabled, state}),
            Colors.transparent,
          );
        }
        // A theme-only change must keep the surrounding app's density/targets.
        expect(theme.materialTapTargetSize, isNull);
        expect(theme.padding, isNull);
        expect(theme.mouseCursor, isNull);
      });
    }

    testWidgets('native Switch paints shared track and thumb in $brightness', (
      tester,
    ) async {
      var value = false;
      final scheme = _scheme(brightness);
      final theme = appSwitchThemeFor(scheme);
      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, setState) => Switch(
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
          ),
          brightness: brightness,
        ),
      );
      final control = find.byType(Switch);
      final originalElement = tester.element(control);
      final size = tester.getSize(control);
      expect(
        tester.renderObject(_paintFor(control)),
        paints..rrect(color: theme.trackColor!.resolve({})),
      );
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(value, isTrue);
      expect(tester.element(control), same(originalElement));
      expect(tester.getSize(control), size);
      expect(
        tester.renderObject(_paintFor(control)),
        paints
          ..rrect(color: scheme.primary)
          ..paragraph(),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('native Switch keeps keyboard focus and semantic activation', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    var value = false;
    var changes = 0;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) => Semantics(
            label: 'Enable cache',
            child: Switch(
              focusNode: focus,
              value: value,
              onChanged: (next) => setState(() {
                value = next;
                changes++;
              }),
            ),
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(value, isTrue);
    expect(changes, 1);
    final node = tester.getSemantics(find.byType(Switch));
    expect(node.label, 'Enable cache');
    expect(node.getSemanticsData().flagsCollection.isToggled, Tristate.isTrue);
    expect(node.getSemanticsData().flagsCollection.isEnabled, Tristate.isTrue);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    binding.performSemanticsAction(
      SemanticsActionEvent(
        type: SemanticsAction.tap,
        nodeId: node.id,
        viewId: tester.view.viewId,
      ),
    );
    await tester.pumpAndSettle();
    expect(value, isFalse);
    expect(changes, 2);
    expect(
      tester
          .getSemantics(find.byType(Switch))
          .getSemanticsData()
          .flagsCollection
          .isToggled,
      Tristate.isFalse,
    );
    semantics.dispose();
  });

  for (final direction in TextDirection.values) {
    testWidgets('native thumb can still be dragged in $direction', (
      tester,
    ) async {
      var value = false;
      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, setState) => Switch(
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
          ),
          direction: direction,
        ),
      );
      final control = find.byType(Switch);
      final sign = direction == TextDirection.ltr ? 1.0 : -1.0;
      await tester.dragFrom(
        tester.getCenter(control) - Offset(10 * sign, 0),
        Offset(42 * sign, 0),
      );
      await tester.pumpAndSettle();
      expect(value, isTrue);
      await tester.dragFrom(
        tester.getCenter(control) + Offset(10 * sign, 0),
        Offset(-42 * sign, 0),
      );
      await tester.pumpAndSettle();
      expect(value, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('SwitchListTile retains one merged label and native control', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var value = false;
    var changes = 0;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) => SwitchListTile(
            title: const Text('Background processing'),
            value: value,
            onChanged: (next) => setState(() {
              value = next;
              changes++;
            }),
          ),
        ),
      ),
    );
    expect(find.byType(SwitchListTile), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
    expect(find.bySemanticsLabel('Background processing'), findsOneWidget);
    await tester.tap(find.text('Background processing'));
    await tester.pumpAndSettle();
    expect(value, isTrue);
    expect(changes, 1);
    expect(
      tester
          .getSemantics(find.byType(Switch))
          .getSemanticsData()
          .flagsCollection
          .isToggled,
      Tristate.isTrue,
    );
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(value, isFalse);
    expect(changes, 2);
    semantics.dispose();
  });

  for (final value in [false, true]) {
    testWidgets(
      'disabled Switch and tile expose state without actions: $value',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          _host(
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Switch(value: value, onChanged: null),
                SwitchListTile(
                  title: const Text('Unavailable'),
                  value: value,
                  onChanged: null,
                ),
              ],
            ),
          ),
        );
        await tester.tap(find.byType(Switch).first);
        await tester.tap(find.text('Unavailable'));
        await tester.pumpAndSettle();
        for (final control in [
          find.byType(Switch).first,
          find.byType(Switch).last,
        ]) {
          final node = tester.getSemantics(control);
          expect(
            node.getSemanticsData().flagsCollection.isEnabled,
            Tristate.isFalse,
          );
          expect(
            node.getSemanticsData().flagsCollection.isToggled,
            value ? Tristate.isTrue : Tristate.isFalse,
          );
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isFalse,
          );
        }
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );
  }

  for (final platform in [
    TargetPlatform.linux,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    testWidgets('adaptive switches inherit shared theme on $platform', (
      tester,
    ) async {
      var tileValue = true;
      final scheme = _scheme(Brightness.light);
      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, setState) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Switch.adaptive(value: true, onChanged: (_) {}),
                SwitchListTile.adaptive(
                  title: const Text('Adaptive switch'),
                  value: tileValue,
                  onChanged: (next) => setState(() => tileValue = next),
                ),
              ],
            ),
          ),
          platform: platform,
        ),
      );
      expect(find.byType(Switch), findsNWidgets(2));
      expect(find.byType(SwitchListTile), findsOneWidget);
      for (final control in find.byType(Switch).evaluate()) {
        expect(
          tester.renderObject(_paintFor(find.byWidget(control.widget))),
          paints
            ..rrect(color: scheme.primary)
            ..paragraph(),
        );
      }
      await tester.tap(find.text('Adaptive switch'));
      await tester.pumpAndSettle();
      expect(tileValue, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  for (final policy in ['app', 'system', 'normal']) {
    testWidgets('theme preserves native motion policy: $policy', (
      tester,
    ) async {
      if (policy == 'system') {
        binding.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
      }
      final value = ValueNotifier(false);
      addTearDown(value.dispose);
      await tester.pumpWidget(
        _host(
          ValueListenableBuilder<bool>(
            valueListenable: value,
            builder: (context, checked, _) =>
                Switch(value: checked, onChanged: (next) => value.value = next),
          ),
          motionDisabled: policy == 'app',
        ),
      );
      await tester.pumpAndSettle();
      final originalElement = tester.element(find.byType(Switch));
      value.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(tester.element(find.byType(Switch)), same(originalElement));
      expect(
        binding.transientCallbackCount,
        policy == 'normal' ? greaterThan(0) : 0,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}

ColorScheme _scheme(Brightness brightness) =>
    ColorScheme.fromSeed(seedColor: Colors.blue, brightness: brightness);

Finder _paintFor(Finder control) =>
    find.descendant(of: control, matching: find.byType(CustomPaint)).last;

Widget _host(
  Widget child, {
  Brightness brightness = Brightness.light,
  TargetPlatform platform = TargetPlatform.linux,
  TextDirection direction = TextDirection.ltr,
  bool motionDisabled = false,
}) {
  final scheme = _scheme(brightness);
  return MaterialApp(
    theme: ThemeData(
      colorScheme: scheme,
      switchTheme: appSwitchThemeFor(scheme),
      adaptations: const [AppSwitchThemeAdaptation()],
      platform: platform,
    ),
    builder: (context, app) => AppMotion(disabled: motionDisabled, child: app!),
    home: Scaffold(
      body: Directionality(
        textDirection: direction,
        child: Center(child: child),
      ),
    ),
  );
}
