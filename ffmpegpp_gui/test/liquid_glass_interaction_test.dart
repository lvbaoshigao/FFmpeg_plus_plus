import 'dart:ui' show Tristate;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_glass_theme.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_mobile_nav.dart';
import 'package:flutter/gestures.dart' show kPressTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _frame = Duration(milliseconds: 16);
const _settleLimit = Duration(seconds: 2);
const _items = [
  LiquidGlassTabItem(icon: Icon(Icons.folder), label: 'Projects'),
  LiquidGlassTabItem(icon: Icon(Icons.list), label: 'Queue'),
  LiquidGlassTabItem(icon: Icon(Icons.add), label: 'Action'),
  LiquidGlassTabItem(icon: Icon(Icons.settings), label: 'Settings'),
];

Finder _tab(int index) => find.bySemanticsLabel(_items[index].label!);
Finder get _bar => find.byKey(const ValueKey('app-library-glass-tab-bar'));
Finder get _selection => find.byWidgetPredicate(
  (widget) =>
      widget is glass.AnimatedGlassIndicator &&
      widget.paintBackground &&
      !widget.paintGlass,
);
Finder get _lens => find.byWidgetPredicate(
  (widget) =>
      widget is glass.AnimatedGlassIndicator &&
      widget.paintGlass &&
      !widget.paintBackground,
);
Finder _icon(int index) =>
    find.descendant(of: _tab(index), matching: find.byType(Icon));
Finder _activeIcon(int index) =>
    find.byIcon((_items[index].icon! as Icon).icon!).last;

// getRect/getSize do not include ancestor scale transforms. These bounds do.
Rect _paintedRect(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

// AnimatedGlassIndicator fills the track. Its jelly Transform is the actual
// slot-sized pill, including the library's pressure and platter transforms.
Rect _selectionRect(WidgetTester tester) => _paintedRect(
  tester,
  find.descendant(of: _selection, matching: find.byType(Transform)).first,
);

double _pressure(WidgetTester tester) =>
    tester.widget<glass.AnimatedGlassIndicator>(_lens).thickness;

Future<Duration> _settle(WidgetTester tester) async {
  final start = tester.binding.clock.now();
  await tester.pumpAndSettle(
    _frame,
    EnginePhase.sendSemanticsUpdate,
    _settleLimit,
  );
  final elapsed = tester.binding.clock.now().difference(start);
  expect(elapsed, lessThanOrEqualTo(_settleLimit));
  return elapsed;
}

void _expectAligned(WidgetTester tester, int index, Size size) {
  final rect = _selectionRect(tester);
  expect(rect.center.dx, closeTo(tester.getCenter(_tab(index)).dx, 0.1));
  expect(rect.width, closeTo(size.width, 0.1));
  expect(rect.height, closeTo(size.height, 0.1));
}

void _expectRest(WidgetTester tester, int index, Size size) {
  expect(find.byType(RawMagnifier), findsNothing);
  expect(_pressure(tester), closeTo(0, 0.001));
  expect(
    tester.widget<glass.AnimatedGlassIndicator>(_lens).velocity,
    closeTo(0, 0.01),
  );
  _expectAligned(tester, index, size);
}

Widget _host(
  AppState state,
  Widget child, {
  bool highContrast = false,
  bool reducedMotion = false,
  TextDirection direction = TextDirection.ltr,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: ThemeData.from(
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.purple),
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(highContrast: highContrast, disableAnimations: reducedMotion),
      child: AppGlassTheme(
        child: Directionality(textDirection: direction, child: child!),
      ),
    ),
    home: Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xFF678B8A)),
          Align(alignment: Alignment.bottomCenter, child: child),
        ],
      ),
    ),
  ),
);

void main() {
  late AppState state;
  late ValueNotifier<int> selected;
  late List<int> callbacks;
  bool? previousMobileOverride;

  setUp(() {
    previousMobileOverride = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
    state = AppState();
    state.config
      ..language = 'en'
      ..navStyle = 'liquid'
      ..selectionIndicatorStyle = 'theme'
      ..mobileNavLiquidGlassEnabled = false
      ..mobileNavHideLabels = false
      ..pluginsEnabled = false;
    selected = ValueNotifier(0);
    callbacks = <int>[];
  });

  tearDown(() {
    selected.dispose();
    state.dispose();
    debugIsMobilePlatformOverride = previousMobileOverride;
  });

  Widget navigation({
    bool integrated = false,
    bool Function(int)? intercept,
    List<LiquidGlassTabItem> items = _items,
  }) => ValueListenableBuilder<int>(
    valueListenable: selected,
    builder: (context, index, child) {
      void onTap(int index) {
        callbacks.add(index);
        selected.value = index;
      }

      return integrated
          ? LiquidGlassMobileNav(selectedIndex: index, onSelected: onTap)
          : AppLiquidTabBar(
              currentIndex: index,
              items: items,
              onTap: onTap,
              onTapIntercept: intercept,
            );
    },
  );

  Future<void> mount(
    WidgetTester tester, {
    bool integrated = false,
    bool highContrast = false,
    bool reducedMotion = false,
    TextDirection direction = TextDirection.ltr,
    bool Function(int)? intercept,
    List<LiquidGlassTabItem> items = _items,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _host(
        state,
        navigation(integrated: integrated, intercept: intercept, items: items),
        highContrast: highContrast,
        reducedMotion: reducedMotion,
        direction: direction,
      ),
    );
    await _settle(tester);
    expect(_bar, findsOneWidget);
    expect(tester.widget(_bar), isA<glass.GlassTabBar>());
    expect(_selection, findsOneWidget);
    expect(_lens, findsOneWidget);
    expect(find.byType(RawMagnifier), findsNothing);
  }

  testWidgets(
    'same-index hold ramps the native lens and reports one callback',
    (tester) async {
      await mount(tester, integrated: true);
      final rest = _selectionRect(tester);
      final tabSize = tester.getSize(_tab(0));
      final press = await tester.startGesture(tester.getCenter(_tab(0)));
      await tester.pump();
      expect(callbacks, isEmpty);
      expect(_pressure(tester), closeTo(0, 0.001));

      await tester.pump(_frame);
      final early = _pressure(tester);
      final earlyShape = _selectionRect(tester);
      expect(early, inExclusiveRange(0, 1));
      expect(earlyShape.width, greaterThan(rest.width));
      await tester.pump(const Duration(milliseconds: 48));
      final rising = _pressure(tester);
      expect(rising, greaterThan(early));
      expect(rising, lessThan(1.2));
      expect(_selectionRect(tester).width, greaterThan(earlyShape.width));
      expect(callbacks, isEmpty);

      // GlassTabBar selects on tap-down confirmation, then keeps the lens held.
      await _settle(tester);
      final held = _selectionRect(tester);
      expect(_pressure(tester), closeTo(1, 0.001));
      expect(held.width / rest.width, inExclusiveRange(1, 1.12));
      expect(held.height / rest.height, inExclusiveRange(1, 1.12));
      expect(tester.getSize(_tab(0)), tabSize);
      expect(callbacks, [0]);
      expect(
        tester.getSemantics(_tab(0)).flagsCollection.isSelected,
        Tristate.isTrue,
      );

      await press.up();
      await tester.pump();
      expect(callbacks, [0]);
      await tester.pump(_frame);
      expect(_pressure(tester), lessThan(1));
      final rebound = await _settle(tester);
      expect(rebound, greaterThan(_frame));
      _expectRest(tester, 0, rest.size);
      expect(callbacks, [0]);
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );

  testWidgets(
    'the native lens follows the pointer and only magnifies nearby tab content',
    (tester) async {
      selected.value = 1;
      await mount(tester);
      final restSize = _selectionRect(tester).size;
      final iconWidths = [
        for (var index = 0; index < _items.length; index++)
          _paintedRect(tester, _activeIcon(index)).width,
      ];
      final firstPoint = tester.getCenter(_tab(1)) - const Offset(0, 10);
      final press = await tester.startGesture(firstPoint);
      await tester.pump();
      await _settle(tester);

      final lens = tester.widget<glass.AnimatedGlassIndicator>(_lens);
      expect(lens.thickness, closeTo(1, 0.001));
      expect(lens.itemCount, _items.length);
      expect(
        lens.borderRadius,
        closeTo(restSize.height / 2, 0.001),
        reason: 'The painted rest bounds retain a small spring tolerance.',
      );
      expect(lens.expansion, EdgeInsets.zero);
      expect(lens.velocity.isFinite, isTrue);
      expect(tester.widget<glass.GlassTabBar>(_bar).magnification, 1.06);
      expect(
        _selectionRect(tester).width,
        lessThan(tester.getSize(_bar).width / 2),
      );
      expect(
        _selectionRect(tester).center.dx,
        closeTo(tester.getCenter(_tab(1)).dx, 1),
      );
      for (var index = 0; index < _items.length; index++) {
        final scale =
            _paintedRect(tester, _activeIcon(index)).width / iconWidths[index];
        expect(scale, inInclusiveRange(0.999, 1.12));
      }
      expect(
        _paintedRect(tester, _activeIcon(1)).width / iconWidths[1],
        greaterThan(1.07),
      );
      expect(
        _paintedRect(tester, _activeIcon(3)).width / iconWidths[3],
        lessThan(1.061),
      );
      expect(callbacks, [1]);

      final secondPoint = tester.getCenter(_tab(2)) + const Offset(0, 10);
      final previousAlignment = lens.alignment;
      await press.moveTo(secondPoint);
      await tester.pump();
      expect(
        tester.widget<glass.AnimatedGlassIndicator>(_lens).alignment,
        previousAlignment,
      );
      await _settle(tester);
      expect(
        _selectionRect(tester).center.dx,
        closeTo(tester.getCenter(_tab(2)).dx, 2),
      );
      expect(
        _paintedRect(tester, _activeIcon(2)).width / iconWidths[2],
        greaterThan(1.07),
      );
      expect(
        _paintedRect(tester, _activeIcon(1)).width / iconWidths[1],
        lessThan(1.061),
      );
      expect(callbacks, [1]);

      await press.up();
      await _settle(tester);
      _expectRest(tester, 2, restSize);
      expect(callbacks, [1, 2]);
      expect(
        _paintedRect(tester, _activeIcon(2)).width,
        closeTo(iconWidths[2], 0.01),
      );
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );

  for (final direction in TextDirection.values) {
    testWidgets(
      'fractional native drag commits the tab under the pointer in $direction',
      (tester) async {
        await mount(tester, direction: direction);
        final rest = _selectionRect(tester);
        final first = tester.getCenter(_tab(0)).dx;
        final last = tester.getCenter(_tab(3)).dx;
        final slotWidth = (last - first) / 3;
        final point = tester.getCenter(_tab(1));
        // Recognize the drag before the tap-down deadline, so only its release
        // reports a callback. Native drag positions are absolute, not deltas
        // measured from the previously selected tab.
        final drag = await tester.startGesture(point);
        await drag.moveBy(Offset(slotWidth.sign * 20, 0));
        await tester.pump();
        await drag.moveTo(point + Offset(slotWidth * 0.6, 0));
        await tester.pump();
        // Sample the continuous spring path rather than one timestamp: it can
        // legitimately cross a whole-tab alignment at any individual frame.
        final previewFractions = <double>[];
        for (var frame = 0; frame < 6; frame++) {
          await tester.pump(_frame);
          final alignment = tester
              .widget<glass.AnimatedGlassIndicator>(_lens)
              .alignment
              .resolve(direction)
              .x;
          previewFractions.add((alignment + 1) * 1.5);
          expect(callbacks, isEmpty);
          expect(selected.value, 0);
        }
        expect(
          previewFractions.map((value) => (value - value.round()).abs()),
          contains(greaterThan(0.05)),
          reason: 'Dragging must preview positions between whole tab slots.',
        );
        expect(callbacks, isEmpty);
        expect(selected.value, 0);
        expect(_pressure(tester), inExclusiveRange(0, 1.2));
        await _settle(tester);
        final preview = _selectionRect(tester).center.dx;
        final logicalFraction =
            (preview - tester.getCenter(_tab(0)).dx) /
            (tester.getCenter(_tab(1)).dx - tester.getCenter(_tab(0)).dx);
        expect(logicalFraction, closeTo(1.6, 0.08));

        await drag.up();
        await _settle(tester);
        expect(callbacks, [2]);
        expect(selected.value, 2);
        _expectRest(tester, 2, rest.size);
        expect(tester.takeException(), isNull);
      },
      semanticsEnabled: true,
    );
  }

  testWidgets(
    'external retargets preserve displacement and velocity before coming to rest',
    (tester) async {
      await mount(tester);
      final rest = _selectionRect(tester);
      final destination = tester.getCenter(_tab(3)).dx;
      selected.value = 3;
      await tester.pump();
      expect(_selectionRect(tester).center.dx, closeTo(rest.center.dx, 0.01));
      await tester.pump(const Duration(milliseconds: 48));
      final before = _selectionRect(tester).center.dx;
      await tester.pump(const Duration(milliseconds: 8));
      final movingRight = _selectionRect(tester).center.dx;
      expect(movingRight, inExclusiveRange(before, destination));
      final velocity = tester
          .widget<glass.AnimatedGlassIndicator>(_lens)
          .velocity;
      expect(velocity, greaterThan(0));

      selected.value = 0;
      await tester.pump();
      expect(_selectionRect(tester).center.dx, closeTo(movingRight, 0.01));
      expect(
        tester.widget<glass.AnimatedGlassIndicator>(_lens).velocity,
        closeTo(velocity, 0.00001),
        reason: 'Retargeting preserves velocity as well as displacement.',
      );
      await tester.pump(const Duration(milliseconds: 8));
      final braking = _selectionRect(tester).center.dx;
      expect(
        braking,
        greaterThan(movingRight),
        reason: 'Retargeting retains momentum.',
      );
      // The library's release spring has a 350ms response. Check that it
      // brakes and reverses within 192ms, without requiring one fixed frame to
      // have travelled all the way back past its earlier position.
      var reversed = false;
      for (var frame = 0; frame < 12; frame++) {
        await tester.pump(_frame);
        final lens = tester.widget<glass.AnimatedGlassIndicator>(_lens);
        if (lens.velocity < 0 && _selectionRect(tester).center.dx < braking) {
          reversed = true;
          break;
        }
      }
      expect(
        reversed,
        isTrue,
        reason: 'The spring must decelerate and return toward its new target.',
      );

      for (final index in [2, 1]) {
        final interrupted = _selectionRect(tester).center.dx;
        selected.value = index;
        await tester.pump();
        expect(_selectionRect(tester).center.dx, closeTo(interrupted, 0.01));
        await tester.pump(_frame);
      }
      final settling = await _settle(tester);
      expect(settling, greaterThan(const Duration(milliseconds: 100)));
      _expectRest(tester, 1, rest.size);
      expect(callbacks, isEmpty);
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );

  testWidgets(
    'action interception survives both native tap and animated drag release',
    (tester) async {
      final actions = <int>[];
      await mount(
        tester,
        intercept: (index) {
          if (index != 2) return false;
          actions.add(index);
          return true;
        },
      );
      final rest = _selectionRect(tester);
      await tester.tap(_tab(2));
      await _settle(tester);
      expect(actions, [2]);
      expect(callbacks, isEmpty);
      _expectRest(tester, 0, rest.size);

      final target = tester.getCenter(_tab(2));
      final drag = await tester.startGesture(tester.getCenter(_tab(0)));
      await drag.moveBy(const Offset(20, 0));
      await tester.pump();
      await drag.moveTo(target);
      await tester.pump();
      await _settle(tester);
      expect(_selectionRect(tester).center.dx, greaterThan(rest.center.dx));
      expect(actions, [2]);
      expect(callbacks, isEmpty);
      await drag.up();
      await _settle(tester);
      expect(actions, [2, 2]);
      expect(callbacks, isEmpty);
      expect(selected.value, 0);
      _expectRest(tester, 0, rest.size);
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );

  testWidgets(
    'cancelling and repressing interrupts native pressure without extra callbacks',
    (tester) async {
      await mount(tester);
      final rest = _selectionRect(tester);
      final point = tester.getCenter(_tab(0));
      final first = await tester.startGesture(point);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      final rising = _pressure(tester);
      expect(rising, inExclusiveRange(0, 1));
      await first.cancel();
      await tester.pump();
      expect(_pressure(tester), closeTo(rising, 0.00001));
      expect(callbacks, isEmpty);
      await tester.pump(_frame);
      final interrupted = _pressure(tester);
      expect((interrupted - rising).abs(), lessThan(0.25));

      final second = await tester.startGesture(point);
      await tester.pump();
      expect(_pressure(tester), closeTo(interrupted, 0.00001));
      await tester.pump(_frame);
      expect((_pressure(tester) - interrupted).abs(), lessThan(0.25));
      await _settle(tester);
      expect(_pressure(tester), closeTo(1, 0.001));
      expect(callbacks, [0]);
      await second.up();
      await _settle(tester);
      expect(callbacks, [0]);
      _expectRest(tester, 0, rest.size);
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );

  for (final highContrast in [false, true]) {
    testWidgets(
      '${highContrast ? 'high contrast' : 'reduced motion'} keeps input and semantics without optical magnification',
      (tester) async {
        await mount(
          tester,
          highContrast: highContrast,
          reducedMotion: !highContrast,
        );
        final nativeBar = tester.widget<glass.GlassTabBar>(_bar);
        expect(nativeBar.quality, glass.GlassQuality.minimal);
        expect(nativeBar.backgroundQuality, glass.GlassQuality.minimal);
        expect(nativeBar.magnification, 1);
        expect(
          nativeBar.interactionBehavior,
          glass.GlassInteractionBehavior.none,
        );
        expect(nativeBar.settings!.blur, 0);
        expect(nativeBar.settings!.frost, 0);
        expect(nativeBar.settings!.glassColor.a, 1);
        final restSize = _selectionRect(tester).size;
        selected.value = 2;
        await tester.pump();
        if (!highContrast) _expectRest(tester, 2, restSize);
        await _settle(tester);
        _expectRest(tester, 2, restSize);
        final semantics = tester.getSemantics(_tab(2));
        expect(semantics.flagsCollection.isButton, isTrue);
        expect(semantics.flagsCollection.isSelected, Tristate.isTrue);
        expect(callbacks, isEmpty);
        final iconBounds = _paintedRect(tester, _icon(2));

        final press = await tester.startGesture(tester.getCenter(_tab(2)));
        await tester.pump();
        await tester.pump(_frame);
        expect(callbacks, isEmpty);
        // With reduced motion there are no animation frames to keep
        // pumpAndSettle advancing until the tap-down confirmation deadline.
        await tester.pump(kPressTimeout);
        await _settle(tester);
        _expectAligned(tester, 2, restSize);
        expect(_paintedRect(tester, _icon(2)), iconBounds);
        expect(find.byType(RawMagnifier), findsNothing);
        expect(callbacks, [2]);
        await press.up();
        await _settle(tester);
        expect(callbacks, [2]);
        _expectRest(tester, 2, restSize);

        tester.semantics.tap(find.semantics.byLabel('Projects'));
        await _settle(tester);
        expect(callbacks, [2, 0]);
        _expectRest(tester, 0, restSize);
        expect(tester.takeException(), isNull);
      },
      semanticsEnabled: true,
    );
  }

  testWidgets(
    'disposing during pointer and selection springs leaves no scheduled work',
    (tester) async {
      await mount(tester);
      final press = await tester.startGesture(tester.getCenter(_tab(3)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      expect(_pressure(tester), greaterThan(0));
      selected.value = 2;
      await tester.pump();
      await tester.pump(_frame);
      await tester.pumpWidget(const SizedBox.shrink());
      await press.up();
      await _settle(tester);
      // Advance past gesture deadlines to expose retained callbacks after dispose.
      await tester.pump(_settleLimit);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(callbacks, isEmpty);
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );

  testWidgets(
    'static icon builders stay cached throughout pressure and drag frames',
    (tester) async {
      final builds = List<int>.filled(4, 0);
      final items = [
        for (var index = 0; index < 4; index++)
          LiquidGlassTabItem.builder(
            label: 'Cached $index',
            iconBuilder: (color) {
              builds[index]++;
              return Icon(
                Icons.circle,
                key: ValueKey('cached-icon-$index'),
                color: color,
              );
            },
          ),
      ];
      await mount(tester, items: items);
      final initialBuilds = List<int>.of(builds);
      expect(initialBuilds, everyElement(greaterThan(0)));
      // The official bar renders separate inactive/active rows. The stable
      // inactive row and both prebuilt icon palettes must survive motion frames.
      final elements = [
        for (var index = 0; index < 4; index++)
          tester.element(find.byKey(ValueKey('cached-icon-$index')).first),
      ];
      final drag = await tester.startGesture(
        tester.getCenter(find.bySemanticsLabel('Cached 0')),
      );
      await drag.moveBy(const Offset(20, 0));
      await tester.pump();
      for (var frame = 0; frame < 6; frame++) {
        await drag.moveBy(const Offset(8, 0));
        await tester.pump(_frame);
        expect(builds, initialBuilds);
      }
      expect(_pressure(tester), greaterThan(0));
      expect(callbacks, isEmpty);
      expect([
        for (var index = 0; index < 4; index++)
          tester.element(find.byKey(ValueKey('cached-icon-$index')).first),
      ], orderedEquals(elements));
      await drag.up();
      await _settle(tester);
      expect(callbacks, hasLength(1));
      expect(_pressure(tester), closeTo(0, 0.001));
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );
}
