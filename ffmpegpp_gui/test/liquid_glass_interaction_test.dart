import 'dart:ui' show Tristate;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_mobile_nav.dart';
import 'package:flutter_test/flutter_test.dart';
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

Finder _tab(int index) => find.byKey(ValueKey('app-tab-$index'));
Finder get _selection => find.byKey(const ValueKey('app-tab-selection'));
Finder get _dragSurface => find.byKey(const ValueKey('app-tab-drag-surface'));
Finder get _lens => find.byType(RawMagnifier);
Finder _icon(int index) =>
    find.descendant(of: _tab(index), matching: find.byType(Icon));

// getRect/getSize do not include ancestor scale transforms. These bounds do.
Rect _paintedRect(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

double _lensScale(WidgetTester tester) =>
    tester.widget<RawMagnifier>(_lens).magnificationScale;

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

void _expectRest(WidgetTester tester, int index, Size size) {
  expect(_lens, findsNothing);
  final rect = _paintedRect(tester, _selection);
  expect(rect.center.dx, closeTo(tester.getCenter(_tab(index)).dx, 0.1));
  expect(rect.width, closeTo(size.width, 0.1));
  expect(rect.height, closeTo(size.height, 0.1));
}

Widget _host(
  AppState state,
  Widget child, {
  bool highContrast = false,
  bool reducedMotion = false,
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
      child: child!,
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
      ),
    );
    await _settle(tester);
    expect(_dragSurface, findsOneWidget);
    expect(tester.widget(_dragSurface), isA<GestureDetector>());
  }

  testWidgets(
    'same-index hold ramps pressure and commits the original callback on release',
    (tester) async {
      await mount(tester, integrated: true);
      final rest = _paintedRect(tester, _selection);
      final tabBounds = tester.getRect(_tab(0));
      final press = await tester.startGesture(tabBounds.center);
      await tester.pump();
      expect(callbacks, isEmpty);
      expect(_paintedRect(tester, _selection), rest);

      await tester.pump(_frame);
      final early = _lensScale(tester);
      final earlyShape = _paintedRect(tester, _selection);
      expect(early, inExclusiveRange(1.00028, 1.28));
      expect(earlyShape.width, greaterThan(rest.width));
      await tester.pump(const Duration(milliseconds: 48));
      final rising = _lensScale(tester);
      expect(rising, greaterThan(early));
      expect(rising, lessThan(1.305));
      expect(
        _paintedRect(tester, _selection).width,
        greaterThan(earlyShape.width),
      );
      expect(callbacks, isEmpty);

      // Includes the recognizer's long-press deadline while pressure remains held.
      await _settle(tester);
      final held = _paintedRect(tester, _selection);
      expect(_lensScale(tester), closeTo(1.28, 0.001));
      expect(held.width / rest.width, inInclusiveRange(1.07, 1.09));
      expect(held.height / rest.height, inInclusiveRange(1.08, 1.11));
      expect(tester.getRect(_tab(0)), tabBounds);
      expect(callbacks, isEmpty);
      expect(
        tester.getSemantics(_tab(0)).flagsCollection.isSelected,
        Tristate.isTrue,
      );

      await press.up();
      await tester.pump();
      expect(callbacks, [0]);
      expect(_lens, findsOneWidget);
      await tester.pump(_frame);
      expect(_lensScale(tester), lessThan(1.28));
      final rebound = await _settle(tester);
      expect(rebound, greaterThan(_frame));
      _expectRest(tester, 0, rest.size);
      expect(callbacks, [0]);
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );

  testWidgets(
    'the backdrop lens follows the pointer behind subtly magnified content',
    (tester) async {
      selected.value = 1;
      await mount(tester);
      final restSize = _paintedRect(tester, _selection).size;
      final iconWidths = [
        for (var index = 0; index < _items.length; index++)
          _paintedRect(tester, _icon(index)).width,
      ];
      final firstPoint = tester.getCenter(_tab(1)) - const Offset(0, 10);
      final press = await tester.startGesture(firstPoint);
      await tester.pump();
      await _settle(tester);

      final lens = tester.widget<RawMagnifier>(_lens);
      final lensBounds = _paintedRect(tester, _lens);
      expect(lens.magnificationScale, closeTo(1.28, 0.001));
      expect(lens.child, isNull, reason: 'The lens samples the live backdrop.');
      expect(lens.decoration.shape, isA<RoundedRectangleBorder>());
      expect(lens.size.width, lessThan(tester.getSize(_dragSurface).width / 2));
      expect(lensBounds.center.dx, closeTo(firstPoint.dx, 1));
      expect(lens.focalPointOffset.dx.isFinite, isTrue);
      expect(lens.focalPointOffset.dy.isFinite, isTrue);
      final paintOrder = tester.allWidgets.toList();
      expect(
        paintOrder.indexOf(lens),
        lessThan(paintOrder.indexOf(tester.widget(_tab(1)))),
        reason: 'The background lens paints before the interactive icon row.',
      );
      for (var index = 0; index < _items.length; index++) {
        final scale =
            _paintedRect(tester, _icon(index)).width / iconWidths[index];
        expect(scale, inInclusiveRange(0.999, 1.061));
      }
      expect(
        _paintedRect(tester, _icon(1)).width / iconWidths[1],
        greaterThan(1.04),
      );
      expect(
        _paintedRect(tester, _icon(3)).width / iconWidths[3],
        lessThan(1.01),
      );
      final initialAnchor =
          tester
                  .widget<Transform>(
                    find.byKey(
                      const ValueKey('app-tab-content-magnification-1'),
                    ),
                  )
                  .alignment!
              as Alignment;
      expect(initialAnchor.y, lessThan(0));

      final secondPoint = tester.getCenter(_tab(2)) + const Offset(0, 10);
      final previousCenter = _paintedRect(tester, _selection).center.dx;
      await press.moveTo(secondPoint);
      await tester.pump();
      expect(
        _paintedRect(tester, _selection).center.dx,
        closeTo(previousCenter, 0.1),
      );
      await _settle(tester);
      expect(_paintedRect(tester, _lens).center.dx, closeTo(secondPoint.dx, 1));
      expect(
        _paintedRect(tester, _icon(2)).width / iconWidths[2],
        greaterThan(1.04),
      );
      expect(
        _paintedRect(tester, _icon(1)).width / iconWidths[1],
        lessThan(1.01),
      );
      final movedAnchor =
          tester
                  .widget<Transform>(
                    find.byKey(
                      const ValueKey('app-tab-content-magnification-2'),
                    ),
                  )
                  .alignment!
              as Alignment;
      expect(movedAnchor.y, greaterThan(0));
      expect(callbacks, isEmpty);

      await press.up();
      await _settle(tester);
      _expectRest(tester, 2, restSize);
      expect(callbacks, [2]);
      expect(
        _paintedRect(tester, _icon(2)).width,
        closeTo(iconWidths[2], 0.01),
      );
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );

  testWidgets(
    'fractional drag preview preserves the original relative commit calculation',
    (tester) async {
      await mount(tester);
      final rest = _paintedRect(tester, _selection);
      final slotWidth = tester.getSize(_tab(0)).width;
      final origin = tester.getCenter(_tab(0)).dx;
      final last = tester.getCenter(_tab(3)).dx;
      // Contact first previews the touched item. Once the drag wins, both
      // preview and release follow the original delta from currentIndex.
      final drag = await tester.startGesture(tester.getCenter(_tab(2)));
      await tester.pump();
      await tester.pump(_frame);
      expect(_lens, findsOneWidget);
      final beforeRecognition = _paintedRect(tester, _selection).center.dx;
      await drag.moveBy(const Offset(20, 0));
      await tester.pump();
      expect(
        _lens,
        findsOneWidget,
        reason: 'Winning the drag arena keeps pressure active.',
      );
      expect(
        _paintedRect(tester, _selection).center.dx,
        closeTo(beforeRecognition, 0.1),
      );
      await drag.moveBy(Offset(slotWidth * 0.6, 0));
      await tester.pump();
      expect(
        _paintedRect(tester, _selection).center.dx,
        closeTo(beforeRecognition, 0.1),
      );
      await tester.pump(const Duration(milliseconds: 48));
      final preview = _paintedRect(tester, _selection).center.dx;
      expect(preview, inExclusiveRange(origin, last));
      final fraction = (preview - origin) / slotWidth;
      expect((fraction - fraction.round()).abs(), greaterThan(0.05));
      expect(callbacks, isEmpty);
      expect(selected.value, 0);
      expect(_lensScale(tester), inExclusiveRange(1, 1.305));
      await _settle(tester);
      final settledPreview =
          (_paintedRect(tester, _selection).center.dx - origin) / slotWidth;
      expect(settledPreview, closeTo(0.6, 0.01));
      expect(settledPreview.round(), 1);

      await drag.up();
      await _settle(tester);
      expect(callbacks, [1]);
      expect(selected.value, 1);
      _expectRest(tester, 1, rest.size);
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );

  testWidgets(
    'external retargets preserve displacement and velocity before coming to rest',
    (tester) async {
      await mount(tester);
      final rest = _paintedRect(tester, _selection);
      final destination = tester.getCenter(_tab(3)).dx;
      selected.value = 3;
      await tester.pump();
      expect(
        _paintedRect(tester, _selection).center.dx,
        closeTo(rest.center.dx, 0.01),
      );
      await tester.pump(const Duration(milliseconds: 48));
      final before = _paintedRect(tester, _selection).center.dx;
      await tester.pump(const Duration(milliseconds: 8));
      final movingRight = _paintedRect(tester, _selection).center.dx;
      expect(movingRight, inExclusiveRange(before, destination));

      selected.value = 0;
      await tester.pump();
      expect(
        _paintedRect(tester, _selection).center.dx,
        closeTo(movingRight, 0.01),
      );
      await tester.pump(const Duration(milliseconds: 8));
      final braking = _paintedRect(tester, _selection).center.dx;
      expect(
        braking,
        greaterThan(movingRight),
        reason: 'Retargeting retains momentum.',
      );
      await tester.pump(const Duration(milliseconds: 48));
      expect(_paintedRect(tester, _selection).center.dx, lessThan(braking));

      for (final index in [2, 1]) {
        final interrupted = _paintedRect(tester, _selection).center.dx;
        selected.value = index;
        await tester.pump();
        expect(
          _paintedRect(tester, _selection).center.dx,
          closeTo(interrupted, 0.01),
        );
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
    'action interception survives both tap and animated drag release',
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
      final rest = _paintedRect(tester, _selection);
      await tester.tap(_tab(2));
      await _settle(tester);
      expect(actions, [2]);
      expect(callbacks, isEmpty);
      _expectRest(tester, 0, rest.size);

      final drag = await tester.startGesture(tester.getCenter(_tab(0)));
      await drag.moveBy(const Offset(20, 0));
      await tester.pump();
      await drag.moveBy(Offset(tester.getSize(_tab(0)).width * 1.6, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 64));
      expect(
        _paintedRect(tester, _selection).center.dx,
        greaterThan(rest.center.dx),
      );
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
    'cancelling and repressing interrupts pressure without resetting the lens',
    (tester) async {
      await mount(tester);
      final rest = _paintedRect(tester, _selection);
      final point = tester.getCenter(_tab(0));
      final first = await tester.startGesture(point);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      final rising = _lensScale(tester);
      await first.cancel();
      await tester.pump();
      expect(_lensScale(tester), closeTo(rising, 0.00001));
      expect(callbacks, isEmpty);
      await tester.pump(_frame);
      final interrupted = _lensScale(tester);
      expect((interrupted - rising).abs() / 0.28, lessThan(0.25));

      final second = await tester.startGesture(point);
      await tester.pump();
      expect(_lensScale(tester), closeTo(interrupted, 0.00001));
      await tester.pump(_frame);
      expect((_lensScale(tester) - interrupted).abs() / 0.28, lessThan(0.25));
      await _settle(tester);
      expect(_lensScale(tester), closeTo(1.28, 0.001));
      expect(callbacks, isEmpty);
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
      '${highContrast ? 'high contrast' : 'reduced motion'} keeps input and semantics without lens motion',
      (tester) async {
        await mount(
          tester,
          highContrast: highContrast,
          reducedMotion: !highContrast,
        );
        final restSize = _paintedRect(tester, _selection).size;
        selected.value = 2;
        await tester.pump();
        _expectRest(tester, 2, restSize);
        final semantics = tester.getSemantics(_tab(2));
        expect(semantics.flagsCollection.isButton, isTrue);
        expect(semantics.flagsCollection.isSelected, Tristate.isTrue);
        expect(callbacks, isEmpty);
        final iconBounds = _paintedRect(tester, _icon(2));

        final press = await tester.startGesture(tester.getCenter(_tab(2)));
        await tester.pump();
        await tester.pump(_frame);
        await _settle(tester);
        _expectRest(tester, 2, restSize);
        expect(_paintedRect(tester, _icon(2)), iconBounds);
        expect(callbacks, isEmpty);
        await press.up();
        await _settle(tester);
        expect(callbacks, [2]);

        tester.semantics.tap(find.semantics.byLabel('Projects'));
        await tester.pump();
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
      expect(_lens, findsOneWidget);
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
      final elements = [
        for (var index = 0; index < 4; index++)
          tester.element(find.byKey(ValueKey('cached-icon-$index'))),
      ];
      final drag = await tester.startGesture(tester.getCenter(_tab(0)));
      await drag.moveBy(const Offset(20, 0));
      await tester.pump();
      for (var frame = 0; frame < 6; frame++) {
        await drag.moveBy(const Offset(8, 0));
        await tester.pump(_frame);
        expect(builds, initialBuilds);
      }
      expect(_lens, findsOneWidget);
      expect(callbacks, isEmpty);
      expect([
        for (var index = 0; index < 4; index++)
          tester.element(find.byKey(ValueKey('cached-icon-$index'))),
      ], orderedEquals(elements));
      await drag.up();
      await _settle(tester);
      expect(callbacks, hasLength(1));
      expect(_lens, findsNothing);
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );
}
