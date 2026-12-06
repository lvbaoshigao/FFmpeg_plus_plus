import 'dart:ui' show Tristate;

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_mobile_nav.dart';
import 'package:ffmpegpp_gui/widgets/tabler_icon.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _labels = ['Projects', 'Queue', 'Configs', 'Settings', 'Plugins'];

Finder _tab(int slot) => find.byKey(ValueKey('app-tab-$slot'));

Finder get _selection => find.byKey(const ValueKey('app-tab-selection'));

Color _iconColor(WidgetTester tester, int slot) {
  final icon = find.descendant(
    of: _tab(slot),
    matching: find.byType(TablerIcon),
  );
  return tester.widget<TablerIcon>(icon).color ??
      IconTheme.of(tester.element(icon)).color!;
}

Color _labelColor(WidgetTester tester, int slot) => tester
    .widget<Text>(find.descendant(of: _tab(slot), matching: find.byType(Text)))
    .style!
    .color!;

void _expectForeground(WidgetTester tester, int slot, Color color) {
  expect(_iconColor(tester, slot), color, reason: '${_labels[slot]} icon');
  expect(_labelColor(tester, slot), color, reason: '${_labels[slot]} label');
}

void _expectSelected(WidgetTester tester, int selectedSlot, int count) {
  for (var slot = 0; slot < count; slot++) {
    final node = tester.getSemantics(_tab(slot));
    expect(node.label, _labels[slot]);
    expect(node.flagsCollection.isButton, isTrue);
    expect(
      node.flagsCollection.isSelected,
      slot == selectedSlot ? Tristate.isTrue : Tristate.isFalse,
    );
  }
}

Widget _host(
  AppState state,
  Widget child, {
  Brightness brightness = Brightness.light,
  EdgeInsets safeInsets = EdgeInsets.zero,
  bool highContrast = false,
  bool reducedMotion = false,
  double textScale = 1,
  VoidCallback? onBackgroundTap,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: ThemeData.from(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF8D35B5),
        brightness: brightness,
      ),
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        padding: safeInsets,
        viewPadding: safeInsets,
        highContrast: highContrast,
        disableAnimations: reducedMotion,
        textScaler: TextScaler.linear(textScale),
      ),
      child: child!,
    ),
    home: Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onBackgroundTap,
              child: const ColoredBox(color: Color(0xFF678B8A)),
            ),
          ),
          Align(alignment: Alignment.bottomCenter, child: child),
        ],
      ),
    ),
  ),
);

void _prepareView(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  late AppState state;
  late ValueNotifier<int> selected;
  late List<int> selections;
  bool? previousMobileOverride;

  setUp(() {
    previousMobileOverride = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
    state = AppState();
    state.config
      ..language = 'en'
      ..navStyle = 'blur'
      ..selectionIndicatorStyle = 'theme'
      ..mobileNavLiquidGlassEnabled = false
      ..mobileNavHideLabels = false
      ..pluginsEnabled = false
      ..glassBlur = 18;
    selected = ValueNotifier(0);
    selections = <int>[];
  });

  tearDown(() {
    selected.dispose();
    state.dispose();
    debugIsMobilePlatformOverride = previousMobileOverride;
  });

  Widget navigation({bool acceptTaps = true}) => ValueListenableBuilder<int>(
    valueListenable: selected,
    builder: (context, index, child) => LiquidGlassMobileNav(
      selectedIndex: index,
      onSelected: (destination) {
        selections.add(destination);
        if (acceptTaps) selected.value = destination;
      },
    ),
  );

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    EdgeInsets safeInsets = EdgeInsets.zero,
    Brightness brightness = Brightness.light,
    bool highContrast = false,
    bool reducedMotion = false,
    bool acceptTaps = true,
    double textScale = 1,
    VoidCallback? onBackgroundTap,
  }) async {
    _prepareView(tester, size);
    await tester.pumpWidget(
      _host(
        state,
        navigation(acceptTaps: acceptTaps),
        brightness: brightness,
        safeInsets: safeInsets,
        highContrast: highContrast,
        reducedMotion: reducedMotion,
        textScale: textScale,
        onBackgroundTap: onBackgroundTap,
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final pluginsEnabled in [false, true]) {
    testWidgets(
      'each destination emits its stable ID once, plugins=$pluginsEnabled',
      (tester) async {
        state.config.pluginsEnabled = pluginsEnabled;
        final destinations = pluginsEnabled ? [0, 1, 2, 3, 5] : [0, 1, 2, 3];
        await mount(tester);
        expect(find.byType(AppLiquidTabBar), findsOneWidget);
        expect(selections, isEmpty);
        _expectSelected(tester, 0, destinations.length);
        expect(
          find.bySemanticsLabel('Plugins'),
          pluginsEnabled ? findsOneWidget : findsNothing,
        );

        for (var slot = 0; slot < destinations.length; slot++) {
          await tester.tap(_tab(slot));
          await tester.pumpAndSettle();
          expect(selections, destinations.take(slot + 1).toList());
          expect(selected.value, destinations[slot]);
          _expectSelected(tester, slot, destinations.length);
          expect(
            tester.getCenter(_selection).dx,
            closeTo(tester.getCenter(_tab(slot)).dx, 0.01),
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('parent updates select pages without navigation callbacks', (
    tester,
  ) async {
    state.config.pluginsEnabled = true;
    await mount(tester, acceptTaps: false);
    final navElement = tester.element(find.byType(LiquidGlassMobileNav));
    final tabBounds = [
      for (var slot = 0; slot < 5; slot++) tester.getRect(_tab(slot)),
    ];

    for (final (destination, slot) in [(5, 4), (2, 2), (3, 3)]) {
      selected.value = destination;
      await tester.pumpAndSettle();
      expect(selections, isEmpty);
      _expectSelected(tester, slot, 5);
      expect(
        tester.getCenter(_selection).dx,
        closeTo(tester.getCenter(_tab(slot)).dx, 0.01),
      );
    }
    expect(tester.element(find.byType(LiquidGlassMobileNav)), same(navElement));
    expect([
      for (var slot = 0; slot < 5; slot++) tester.getRect(_tab(slot)),
    ], tabBounds);

    // The callback reports a request; only the parent can accept the new page.
    await tester.tap(_tab(1));
    await tester.pumpAndSettle();
    expect(selections, [1]);
    expect(selected.value, 3);
    _expectSelected(tester, 3, 5);
    selected.value = 1;
    await tester.pumpAndSettle();
    expect(selections, [1]);
    _expectSelected(tester, 1, 5);
  });

  for (final (size, insets) in [
    (const Size(320, 640), const EdgeInsets.only(bottom: 20)),
    (const Size(390, 844), const EdgeInsets.only(bottom: 34)),
    (const Size(768, 390), const EdgeInsets.fromLTRB(44, 0, 24, 21)),
  ]) {
    testWidgets('glass keeps safe margins and touch targets at $size', (
      tester,
    ) async {
      state.config.pluginsEnabled = true;
      var backgroundTaps = 0;
      await mount(
        tester,
        size: size,
        safeInsets: insets,
        onBackgroundTap: () => backgroundTaps++,
      );
      final surface = tester.getRect(find.byType(MobileGlassSurface));
      expect(surface.left, greaterThanOrEqualTo(insets.left + 24));
      expect(surface.right, lessThanOrEqualTo(size.width - insets.right - 24));
      expect(surface.width, lessThanOrEqualTo(420));
      expect(surface.height, closeTo(60, 0.01));
      expect(surface.bottom, closeTo(size.height - insets.bottom - 8, 0.01));
      expect(find.byType(BackdropFilter), findsOneWidget);

      for (var slot = 0; slot < 5; slot++) {
        final target = tester.getRect(_tab(slot));
        expect(target.width, greaterThanOrEqualTo(44));
        expect(target.height, greaterThanOrEqualTo(48));
        expect(surface.contains(target.topLeft), isTrue);
        expect(surface.contains(target.bottomRight), isTrue);
        if (slot > 0) {
          expect(
            target.left,
            closeTo(tester.getRect(_tab(slot - 1)).right, 0.01),
          );
        }
      }

      // The visible shadow and surrounding gap must leave the page interactive.
      for (final point in [
        surface.centerLeft - const Offset(8, 0),
        surface.centerRight + const Offset(8, 0),
        surface.topCenter - const Offset(0, 3),
        surface.bottomCenter + const Offset(0, 4),
      ]) {
        await tester.tapAt(point);
      }
      expect(backgroundTaps, 4);
      expect(selections, isEmpty);

      // A painted selection must not consume taps, including repeated selection.
      await tester.tapAt(tester.getCenter(_selection));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getRect(_tab(0)).topLeft + const Offset(1, 1));
      await tester.pumpAndSettle();
      await tester.tapAt(
        tester.getRect(_tab(4)).bottomRight - const Offset(1, 1),
      );
      await tester.pumpAndSettle();
      expect(selections, [0, 0, 5]);
      expect(backgroundTaps, 4);
      _expectSelected(tester, 4, 5);
      expect(tester.takeException(), isNull);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'icon and label neutral foreground transition completes at 300ms in $brightness',
      (tester) async {
        await mount(tester, brightness: brightness);
        final scheme = Theme.of(tester.element(find.byType(AppLiquidTabBar)))
            .colorScheme;
        final muted = _iconColor(tester, 1);
        expect(muted, isNot(scheme.onSurface));
        _expectForeground(tester, 0, scheme.onSurface);
        _expectForeground(tester, 1, muted);
        final bounds = tester.getRect(_tab(1));

        selected.value = 1;
        await tester.pump();
        _expectSelected(tester, 1, 4);
        _expectForeground(tester, 0, scheme.onSurface);
        _expectForeground(tester, 1, muted);
        await tester.pump(const Duration(milliseconds: 150));
        final outgoing = _iconColor(tester, 0);
        final incoming = _iconColor(tester, 1);
        expect(outgoing, isNot(scheme.onSurface));
        expect(outgoing, isNot(muted));
        expect(incoming, isNot(muted));
        expect(incoming, isNot(scheme.onSurface));
        _expectForeground(tester, 0, outgoing);
        _expectForeground(tester, 1, incoming);

        await tester.pump(const Duration(milliseconds: 150));
        _expectForeground(tester, 0, muted);
        _expectForeground(tester, 1, scheme.onSurface);
        expect(tester.getRect(_tab(1)), bounds);
        expect(selections, isEmpty);
        // Foreground remains 300ms; physical selection motion settles independently.
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        expect(
          tester.getCenter(_selection).dx,
          closeTo(bounds.center.dx, 0.01),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'high contrast keeps readable semantics and foreground in $brightness',
      (tester) async {
        state.config
          ..cardOpacity = 0
          ..glassClarity = 1;
        await mount(tester, brightness: brightness, highContrast: true);
        final scheme = Theme.of(tester.element(find.byType(AppLiquidTabBar)))
            .colorScheme;
        for (var slot = 0; slot < 4; slot++) {
          _expectForeground(tester, slot, scheme.onSurface);
        }
        expect(find.byType(BackdropFilter), findsNothing);
        _expectSelected(tester, 0, 4);

        tester.semantics.tap(find.semantics.byLabel('Queue'));
        await tester.pump();
        expect(selections, [1]);
        _expectSelected(tester, 1, 4);
        for (var slot = 0; slot < 4; slot++) {
          _expectForeground(tester, slot, scheme.onSurface);
        }
        final decoration =
            tester
                    .widget<DecoratedBox>(
                      find.descendant(
                        of: _selection,
                        matching: find.byType(DecoratedBox),
                      ),
                    )
                    .decoration
                as BoxDecoration;
        expect(decoration.color!.a, 1);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'reduced motion applies neutral foreground and selection immediately in $brightness',
      (tester) async {
        await mount(tester, brightness: brightness, reducedMotion: true);
        final scheme = Theme.of(tester.element(find.byType(AppLiquidTabBar)))
            .colorScheme;
        final muted = _iconColor(tester, 3);
        expect(find.byType(BackdropFilter), findsNothing);
        selected.value = 3;
        await tester.pump();
        _expectSelected(tester, 3, 4);
        _expectForeground(tester, 0, muted);
        _expectForeground(tester, 3, scheme.onSurface);
        expect(
          tester.getCenter(_selection).dx,
          closeTo(tester.getCenter(_tab(3)).dx, 0.01),
        );
        expect(selections, isEmpty);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(selections, [0]);
        _expectSelected(tester, 0, 4);
        _expectForeground(tester, 0, scheme.onSurface);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('glass action interception and drag each invoke one callback', (
    tester,
  ) async {
    _prepareView(tester, const Size(390, 844));
    final intercepted = <int>[];
    await tester.pumpWidget(
      _host(
        state,
        ValueListenableBuilder<int>(
          valueListenable: selected,
          builder: (context, index, child) => AppLiquidTabBar(
            currentIndex: index,
            items: const [
              LiquidGlassTabItem(icon: Icon(Icons.folder), label: 'First'),
              LiquidGlassTabItem(icon: Icon(Icons.list), label: 'Second'),
              LiquidGlassTabItem(icon: Icon(Icons.add), label: 'Action'),
            ],
            onTapIntercept: (slot) {
              if (slot != 2) return false;
              intercepted.add(slot);
              return true;
            },
            onTap: (slot) {
              selections.add(slot);
              selected.value = slot;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bounds = [
      for (var slot = 0; slot < 3; slot++) tester.getRect(_tab(slot)),
    ];
    await tester.tap(_tab(2));
    await tester.pumpAndSettle();
    expect(intercepted, [2]);
    expect(selections, isEmpty);
    expect(selected.value, 0);

    final drag = await tester.startGesture(tester.getCenter(_tab(0)));
    await drag.moveBy(const Offset(20, 0));
    await tester.pump();
    await drag.moveTo(tester.getCenter(_tab(1)));
    await tester.pump();
    expect(selections, isEmpty);
    await drag.up();
    await tester.pumpAndSettle();
    expect(selections, [1]);
    expect(intercepted, [2]);
    expect(selected.value, 1);

    await tester.longPress(_tab(0));
    await tester.pumpAndSettle();
    expect(selections, [1, 0]);
    expect(intercepted, [2]);
    expect([
      for (var slot = 0; slot < 3; slot++) tester.getRect(_tab(slot)),
    ], bounds);
    expect(tester.takeException(), isNull);
  });

  testWidgets('explicit colors survive pointer cancellation and selection', (
    tester,
  ) async {
    _prepareView(tester, const Size(390, 844));
    await tester.pumpWidget(
      _host(
        state,
        ValueListenableBuilder<int>(
          valueListenable: selected,
          builder: (context, index, child) => AppLiquidTabBar(
            currentIndex: index,
            selectedColor: Colors.amber,
            unselectedColor: Colors.teal,
            onTap: (slot) {
              selections.add(slot);
              selected.value = slot;
            },
            items: const [
              LiquidGlassTabItem(
                icon: TablerIcon(TablerGlyph.movie),
                label: 'Projects',
              ),
              LiquidGlassTabItem(
                icon: TablerIcon(TablerGlyph.listDetails),
                label: 'Queue',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    _expectForeground(tester, 0, Colors.amber);
    _expectForeground(tester, 1, Colors.teal);
    final drag = await tester.startGesture(tester.getCenter(_tab(0)));
    // Cancel before Flutter accepts the drag; an accepted drag completes via
    // onHorizontalDragEnd even for PointerCancelEvent in this SDK.
    await drag.moveBy(const Offset(4, 0));
    await tester.pump();
    await drag.cancel();
    await tester.pumpAndSettle();
    expect(selections, isEmpty);
    expect(selected.value, 0);
    expect(
      tester.getCenter(_selection).dx,
      closeTo(tester.getCenter(_tab(0)).dx, 0.01),
    );
    await tester.tap(_tab(1));
    await tester.pumpAndSettle();
    expect(selections, [1]);
    _expectForeground(tester, 0, Colors.teal);
    _expectForeground(tester, 1, Colors.amber);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hiding the capsule immediately excludes input and semantics', (
    tester,
  ) async {
    _prepareView(tester, const Size(390, 844));
    var hidden = false;
    var backgroundTaps = 0;
    late StateSetter setHostState;
    await tester.pumpWidget(
      _host(
        state,
        StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return LiquidGlassMobileNav(
              selectedIndex: 0,
              onSelected: selections.add,
              hidden: hidden,
            );
          },
        ),
        onBackgroundTap: () => backgroundTaps++,
      ),
    );
    await tester.pumpAndSettle();
    final originalTarget = tester.getCenter(_tab(1));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    setHostState(() => hidden = true);
    await tester.pump();
    expect(find.semantics.byLabel('Queue'), findsNothing);
    await tester.tapAt(originalTarget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(backgroundTaps, 1);
    expect(selections, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text keeps icon-only plugin destinations accessible', (
    tester,
  ) async {
    state.config
      ..pluginsEnabled = true
      ..mobileNavHideLabels = true;
    await mount(
      tester,
      size: const Size(320, 640),
      safeInsets: const EdgeInsets.only(bottom: 20),
      textScale: 3,
    );
    for (var slot = 0; slot < 5; slot++) {
      expect(find.text(_labels[slot]), findsNothing);
      expect(find.bySemanticsLabel(_labels[slot]), findsOneWidget);
      expect(tester.getSize(_tab(slot)).height, greaterThanOrEqualTo(48));
    }
    tester.semantics.tap(find.semantics.byLabel('Plugins'));
    await tester.pumpAndSettle();
    expect(selections, [5]);
    _expectSelected(tester, 4, 5);
    expect(tester.takeException(), isNull);
  });
}
