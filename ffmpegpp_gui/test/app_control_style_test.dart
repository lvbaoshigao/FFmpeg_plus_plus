import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/theme/app_control_style.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _captureKey = ValueKey<String>('control-style-capture');
const _buttonKey = ValueKey<String>('control-style-button');

ThemeData _lightTheme({int seedColor = AppTheme.defaultSeedColor}) =>
    AppTheme.light(seedColor: seedColor, glassEffect: 'none');

ThemeData _darkTheme({int seedColor = AppTheme.defaultSeedColor}) =>
    AppTheme.dark(seedColor: seedColor, glassEffect: 'none');

Future<void> _pumpHost(
  WidgetTester tester,
  Widget child, {
  ThemeData? theme,
  bool reducedMotion = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(760, 700);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? _lightTheme(),
      home: Scaffold(body: Center(child: child)),
      themeAnimationDuration: Duration.zero,
      builder: (context, appChild) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
        child: appChild!,
      ),
    ),
  );
}

Future<Uint8List> _capture(WidgetTester tester, {String? saveAs}) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (saveAs != null) {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File(saveAs);
        await file.parent.create(recursive: true);
        await file.writeAsBytes(png!.buffer.asUint8List(), flush: true);
      }
      return raw!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }))!;
}

int _differentPixels(Uint8List first, Uint8List second) {
  expect(first.length, second.length);
  var changed = 0;
  for (var offset = 0; offset < first.length; offset += 4) {
    final delta =
        (first[offset] - second[offset]).abs() +
        (first[offset + 1] - second[offset + 1]).abs() +
        (first[offset + 2] - second[offset + 2]).abs() +
        (first[offset + 3] - second[offset + 3]).abs();
    if (delta > 6) changed++;
  }
  return changed;
}

Widget _buttonBox({required Key key, required Widget child}) =>
    SizedBox(key: key, width: 176, height: 56, child: child);

AppControlSurface _buttonSurface(WidgetTester tester, Key key) =>
    tester.widget<AppControlSurface>(
      find
          .descendant(
            of: find.byKey(key),
            matching: find.byType(AppControlSurface),
          )
          .first,
    );

Widget _nativeButtonGallery({ValueChanged<Set<int>>? onSelectionChanged}) {
  return SingleChildScrollView(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        _buttonBox(
          key: const ValueKey<String>('native-text'),
          child: TextButton(onPressed: () {}, child: const Text('Text')),
        ),
        _buttonBox(
          key: const ValueKey<String>('native-icon'),
          child: IconButton(onPressed: () {}, icon: const Icon(Icons.add)),
        ),
        _buttonBox(
          key: const ValueKey<String>('native-elevated'),
          child: ElevatedButton(
            onPressed: () {},
            child: const Text('Elevated'),
          ),
        ),
        _buttonBox(
          key: const ValueKey<String>('native-filled'),
          child: FilledButton(onPressed: () {}, child: const Text('Filled')),
        ),
        _buttonBox(
          key: const ValueKey<String>('native-outlined'),
          child: OutlinedButton(
            onPressed: () {},
            child: const Text('Outlined'),
          ),
        ),
        _buttonBox(
          key: const ValueKey<String>('native-segmented'),
          child: AppControlGroup(
            key: const ValueKey<String>('native-segmented-group'),
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment<int>(value: 1, label: Text('One')),
                ButtonSegment<int>(value: 2, label: Text('Two')),
              ],
              selected: const {1},
              onSelectionChanged: onSelectionChanged ?? (_) {},
            ),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Switch(value: false, onChanged: (_) {}),
            const SizedBox(width: 24),
            Switch(value: true, onChanged: (_) {}),
          ],
        ),
      ],
    ),
  );
}

Widget _surface({
  bool pressed = false,
  bool selected = false,
  bool hovered = false,
  bool focused = false,
  bool enabled = true,
  Color? color,
  OutlinedBorder shape = const StadiumBorder(),
}) {
  return RepaintBoundary(
    key: _captureKey,
    child: SizedBox(
      width: 190,
      height: 64,
      child: AppControlSurface(
        pressed: pressed,
        selected: selected,
        hovered: hovered,
        focused: focused,
        enabled: enabled,
        color: color,
        shape: shape,
        child: const Center(child: Text('Surface')),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  test(
    'button styles distinguish flat, outlined and primary actions in both themes',
    () {
      for (final theme in [
        _lightTheme(seedColor: 0xFF087F8B),
        _darkTheme(seedColor: 0xFFB3261E),
      ]) {
        final scheme = theme.colorScheme;
        final style = AppControlStyle.buttonStyle(scheme);
        final disabledBackground = Color.alphaBlend(
          scheme.onSurface.withValues(alpha: 0.04),
          scheme.surfaceContainerLow,
        );

        expect(style.backgroundColor, isNotNull);
        expect(
          style.backgroundColor!.resolve(const <WidgetState>{}),
          AppControlStyle.surface(scheme),
        );
        expect(
          style.backgroundColor!.resolve(const {WidgetState.selected}),
          AppControlStyle.surface(scheme, selected: true),
        );
        expect(
          style.backgroundColor!.resolve(const {WidgetState.pressed}),
          AppControlStyle.surface(scheme),
        );
        expect(
          style.backgroundColor!.resolve(const {WidgetState.disabled}),
          disabledBackground,
        );
        expect(
          style.foregroundColor!.resolve(const <WidgetState>{}),
          scheme.primary,
        );
        expect(
          style.foregroundColor!.resolve(const {WidgetState.disabled}),
          scheme.onSurface.withValues(alpha: 0.38),
        );
        expect(
          style.overlayColor!.resolve(const {WidgetState.focused}),
          scheme.primary.withValues(alpha: 0.14),
        );
        expect(
          style.overlayColor!.resolve(const {WidgetState.pressed}),
          scheme.onSurface.withValues(alpha: 0.045),
        );
        expect(
          style.overlayColor!.resolve(const {WidgetState.disabled}),
          Colors.transparent,
        );
        expect(style.backgroundBuilder, isNotNull);
        expect(
          style.shape!.resolve(const <WidgetState>{}),
          isA<RoundedRectangleBorder>(),
        );
        expect(style.side!.resolve(const <WidgetState>{})!.width, 1);
        final flat = AppControlStyle.buttonStyle(
          scheme,
          appearance: AppControlAppearance.flat,
        );
        final outlined = AppControlStyle.buttonStyle(scheme, outlined: true);
        expect(flat.backgroundColor!.resolve({}), Colors.transparent);
        expect(flat.side!.resolve({}), BorderSide.none);
        expect(outlined.backgroundColor!.resolve({}), Colors.transparent);
        expect(outlined.side!.resolve({})!.color.a, greaterThan(0));
        expect(style.elevation!.resolve(const <WidgetState>{}), 0);
        expect(
          style.shadowColor!.resolve(const <WidgetState>{}),
          Colors.transparent,
        );
      }

      final scheme = _lightTheme().colorScheme;
      expect(
        AppControlStyle.buttonStyle(
          scheme,
          emphasized: true,
        ).backgroundColor!.resolve(const <WidgetState>{}),
        AppControlStyle.surface(scheme, selected: true),
      );
      expect(
        AppControlStyle.buttonStyle(
          scheme,
          icon: true,
        ).shape!.resolve(const <WidgetState>{}),
        isA<CircleBorder>(),
      );
    },
  );

  testWidgets(
    'native button roles preserve interaction without painting identical faces',
    (tester) async {
      var selectedValues = <Set<int>>[];
      await _pumpHost(
        tester,
        RepaintBoundary(
          key: _captureKey,
          child: ColoredBox(
            color: _lightTheme().scaffoldBackgroundColor,
            child: SizedBox(
              width: 420,
              height: 560,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: _nativeButtonGallery(
                  onSelectionChanged: (values) =>
                      selectedValues = [...selectedValues, values],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final nativeIdle = await _capture(
        tester,
        saveAs: 'build/control_style_native.png',
      );
      final nativePress = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('native-text'))),
      );
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 120));
      final nativePressed = await _capture(
        tester,
        saveAs: 'build/control_style_native_pressed.png',
      );
      expect(_differentPixels(nativeIdle, nativePressed), greaterThan(20));
      expect(
        _buttonSurface(tester, const ValueKey<String>('native-text')).pressed,
        isTrue,
      );
      await nativePress.cancel();
      await tester.pumpAndSettle();

      final theme = Theme.of(
        tester.element(find.byKey(const ValueKey<String>('native-text'))),
      );
      final styles = <ButtonStyle?>[
        theme.textButtonTheme.style,
        theme.iconButtonTheme.style,
        theme.elevatedButtonTheme.style,
        theme.filledButtonTheme.style,
        theme.outlinedButtonTheme.style,
        theme.segmentedButtonTheme.style,
      ];
      expect(styles, everyElement(isNotNull));
      final surfaceBuilders = styles
          .map((style) => style!.backgroundBuilder)
          .toSet();
      expect(surfaceBuilders, hasLength(2));
      expect(surfaceBuilders, everyElement(isNotNull));
      expect(
        theme.textButtonTheme.style!.backgroundColor!.resolve({}),
        Colors.transparent,
      );
      expect(
        theme.outlinedButtonTheme.style!.backgroundColor!.resolve({}),
        Colors.transparent,
      );
      expect(
        theme.filledButtonTheme.style!.backgroundColor!.resolve({}),
        isNot(Colors.transparent),
      );
      expect(
        _buttonSurface(
          tester,
          const ValueKey<String>('native-text'),
        ).appearance,
        AppControlAppearance.flat,
      );

      for (final key in const [
        ValueKey<String>('native-text'),
        ValueKey<String>('native-icon'),
        ValueKey<String>('native-elevated'),
        ValueKey<String>('native-filled'),
        ValueKey<String>('native-outlined'),
        ValueKey<String>('native-segmented'),
      ]) {
        expect(
          find.descendant(
            of: find.byKey(key),
            matching: find.byType(AppControlSurface),
          ),
          findsWidgets,
          reason: '$key should build the shared surface widget',
        );
      }

      final groupedSurface = find.descendant(
        of: find.byKey(const ValueKey<String>('native-segmented-group')),
        matching: find.byType(AppControlSurface),
      );
      expect(groupedSurface, findsOneWidget);
      final segmentPress = await tester.startGesture(
        tester.getCenter(find.text('One')),
      );
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.widget<AppControlSurface>(groupedSurface).pressed, isTrue);
      await segmentPress.cancel();
      await tester.pumpAndSettle();
      expect(tester.widget<AppControlSurface>(groupedSurface).pressed, isFalse);
      await tester.tap(find.text('Two'));
      expect(selectedValues, [
        <int>{2},
      ]);
    },
  );

  testWidgets(
    'native controls expose press cancellation, keyboard focus, disabled and selection states',
    (tester) async {
      var taps = 0;
      final highlightStrategy = FocusManager.instance.highlightStrategy;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy = highlightStrategy,
      );
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);
      await _pumpHost(
        tester,
        RepaintBoundary(
          key: _captureKey,
          child: _buttonBox(
            key: _buttonKey,
            child: TextButton(
              focusNode: focusNode,
              onPressed: () => taps++,
              child: const Text('Run'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final surface = find.descendant(
        of: find.byKey(_buttonKey),
        matching: find.byType(AppControlSurface),
      );
      expect(surface, findsOneWidget);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(_buttonKey)),
      );
      await tester.pump(const Duration(milliseconds: 120));
      expect(_buttonSurface(tester, _buttonKey).pressed, isTrue);
      expect(taps, 0);

      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(_buttonSurface(tester, _buttonKey).pressed, isFalse);
      expect(taps, 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focusNode.hasFocus, isTrue);
      expect(_buttonSurface(tester, _buttonKey).focused, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(taps, 2);

      await _pumpHost(
        tester,
        RepaintBoundary(
          key: _captureKey,
          child: _buttonBox(
            key: _buttonKey,
            child: const TextButton(onPressed: null, child: Text('Disabled')),
          ),
        ),
        reducedMotion: true,
      );
      await tester.pumpAndSettle();
      final disabledNode = tester.getSemantics(find.byType(TextButton));
      expect(
        disabledNode.flagsCollection.isEnabled == ui.Tristate.isTrue,
        isFalse,
      );
      expect(_buttonSurface(tester, _buttonKey).enabled, isFalse);
    },
  );

  testWidgets(
    'surface states follow reduced motion, theme changes, and local overrides',
    (tester) async {
      await _pumpHost(tester, _surface(), reducedMotion: true);
      await tester.pump();
      await _capture(tester, saveAs: 'build/control_style_light.png');
      var surface = tester.widget<AppControlSurface>(
        find.byType(AppControlSurface),
      );
      expect(surface.pressed, isFalse);
      expect(surface.selected, isFalse);
      expect(surface.enabled, isTrue);
      final lightScheme = Theme.of(
        tester.element(find.byType(AppControlSurface)),
      ).colorScheme;

      await _pumpHost(tester, _surface(pressed: true), reducedMotion: true);
      await tester.pump();
      final pressedFrame = await _capture(
        tester,
        saveAs: 'build/control_style_pressed.png',
      );
      surface = tester.widget<AppControlSurface>(
        find.byType(AppControlSurface),
      );
      expect(surface.pressed, isTrue);
      await tester.pump(const Duration(milliseconds: 300));
      final laterPressedFrame = await _capture(tester);
      expect(
        _differentPixels(pressedFrame, laterPressedFrame),
        0,
        reason: 'reduced motion paints the target surface without an animation',
      );

      await _pumpHost(tester, _surface(selected: true), reducedMotion: true);
      await tester.pump();
      surface = tester.widget<AppControlSurface>(
        find.byType(AppControlSurface),
      );
      expect(surface.selected, isTrue);

      await _pumpHost(tester, _surface(enabled: false), reducedMotion: true);
      await tester.pump();
      surface = tester.widget<AppControlSurface>(
        find.byType(AppControlSurface),
      );
      expect(surface.enabled, isFalse);

      await _pumpHost(
        tester,
        _surface(hovered: true, focused: true),
        reducedMotion: true,
      );
      await tester.pump();
      surface = tester.widget<AppControlSurface>(
        find.byType(AppControlSurface),
      );
      expect(surface.hovered, isTrue);
      expect(surface.focused, isTrue);

      await _pumpHost(
        tester,
        _surface(),
        theme: _darkTheme(seedColor: 0xFFB3261E),
        reducedMotion: true,
      );
      await tester.pump();
      await _capture(tester, saveAs: 'build/control_style_dark.png');
      final darkScheme = Theme.of(
        tester.element(find.byType(AppControlSurface)),
      ).colorScheme;
      expect(darkScheme.brightness, Brightness.dark);
      expect(
        AppControlStyle.surface(darkScheme),
        isNot(AppControlStyle.surface(lightScheme)),
      );

      await _pumpHost(
        tester,
        _surface(),
        theme: _lightTheme(seedColor: 0xFFB3261E),
        reducedMotion: true,
      );
      await tester.pump();
      final recoloredScheme = Theme.of(
        tester.element(find.byType(AppControlSurface)),
      ).colorScheme;
      expect(recoloredScheme.primary, isNot(lightScheme.primary));
      expect(
        AppControlStyle.surface(recoloredScheme),
        AppControlStyle.surface(lightScheme),
        reason: 'content surface roles stay stable when the accent changes',
      );
      expect(
        AppControlStyle.surface(recoloredScheme, selected: true),
        isNot(AppControlStyle.surface(lightScheme, selected: true)),
        reason: 'selected controls still follow the chosen accent',
      );

      const overrideShape = RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(6)),
      );
      await _pumpHost(
        tester,
        _surface(color: const Color(0xFFEF6C00), shape: overrideShape),
        reducedMotion: true,
      );
      await tester.pump();
      surface = tester.widget<AppControlSurface>(
        find.byType(AppControlSurface),
      );
      expect(surface.color, const Color(0xFFEF6C00));
      expect(surface.shape, overrideShape);
      expect(tester.getSize(find.byKey(_captureKey)), const Size(190, 64));

      await _pumpHost(
        tester,
        _buttonBox(
          key: _buttonKey,
          child: TextButton(
            onPressed: () {},
            style: const ButtonStyle(
              backgroundColor: WidgetStatePropertyAll<Color>(Color(0xFFEF6C00)),
              shape: WidgetStatePropertyAll<OutlinedBorder>(overrideShape),
            ),
            child: const Text('Override'),
          ),
        ),
        reducedMotion: true,
      );
      await tester.pump();
      final button = tester.widget<TextButton>(find.byType(TextButton));
      expect(
        button.style!.backgroundColor!.resolve(const <WidgetState>{}),
        const Color(0xFFEF6C00),
      );
      expect(
        button.style!.shape!.resolve(const <WidgetState>{}),
        overrideShape,
      );
      expect(tester.getSize(find.byKey(_buttonKey)), const Size(176, 56));
    },
  );

  testWidgets(
    'native chips share state-aware outlines and preserve selection callbacks',
    (tester) async {
      var selected = false;
      final choiceChanges = <bool>[];
      var actionTaps = 0;
      await _pumpHost(
        tester,
        StatefulBuilder(
          builder: (context, setState) => RepaintBoundary(
            key: _captureKey,
            child: SizedBox(
              width: 360,
              height: 112,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ChoiceChip(
                    key: const ValueKey<String>('native-choice-chip'),
                    label: const Text('Choice'),
                    selected: selected,
                    onSelected: (value) {
                      choiceChanges.add(value);
                      setState(() => selected = value);
                    },
                  ),
                  ActionChip(
                    key: const ValueKey<String>('native-action-chip'),
                    label: const Text('Action'),
                    onPressed: () => actionTaps++,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final idle = await _capture(
        tester,
        saveAs: 'build/control_style_chips.png',
      );
      expect(
        Theme.of(tester.element(find.byType(ChoiceChip))).chipTheme.shape,
        isNotNull,
      );
      expect(
        tester
                .getSemantics(
                  find.byKey(const ValueKey<String>('native-choice-chip')),
                )
                .flagsCollection
                .isSelected ==
            ui.Tristate.isTrue,
        isFalse,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('native-choice-chip')),
      );
      await tester.pumpAndSettle();
      expect(choiceChanges, [true]);
      expect(
        tester
                .getSemantics(
                  find.byKey(const ValueKey<String>('native-choice-chip')),
                )
                .flagsCollection
                .isSelected ==
            ui.Tristate.isTrue,
        isTrue,
      );
      final selectedFrame = await _capture(tester);
      expect(_differentPixels(idle, selectedFrame), greaterThan(20));

      final choicePress = await tester.startGesture(
        tester.getCenter(
          find.byKey(const ValueKey<String>('native-choice-chip')),
        ),
      );
      await tester.pump(const Duration(milliseconds: 70));
      final choicePressed = await _capture(tester);
      expect(_differentPixels(selectedFrame, choicePressed), greaterThan(8));
      await choicePress.cancel();
      await tester.pumpAndSettle();
      expect(choiceChanges, [true]);

      final actionPress = await tester.startGesture(
        tester.getCenter(
          find.byKey(const ValueKey<String>('native-action-chip')),
        ),
      );
      await tester.pump(const Duration(milliseconds: 70));
      final actionPressed = await _capture(
        tester,
        saveAs: 'build/control_style_chip_pressed.png',
      );
      expect(_differentPixels(selectedFrame, actionPressed), greaterThan(8));
      expect(actionTaps, 0);
      await actionPress.cancel();
      await tester.pumpAndSettle();
      expect(actionTaps, 0);

      await tester.tap(
        find.byKey(const ValueKey<String>('native-action-chip')),
      );
      expect(actionTaps, 1);
    },
  );

  testWidgets('flat controls preserve the backdrop and explicit transparency', (
    tester,
  ) async {
    for (final theme in [_lightTheme(), _darkTheme()]) {
      Widget host(Widget child) => RepaintBoundary(
        key: _captureKey,
        child: ColoredBox(
          color: const Color(0xFF3F887D),
          child: SizedBox(width: 200, height: 64, child: Center(child: child)),
        ),
      );
      const content = SizedBox(
        key: ValueKey('flat-control-child'),
        width: 160,
        height: 40,
      );
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await _pumpHost(tester, host(content), theme: theme, reducedMotion: true);
      await tester.pumpAndSettle();
      final backdrop = await _capture(tester);
      await _pumpHost(
        tester,
        host(AppControl(focusNode: focus, onTap: () {}, child: content)),
        theme: theme,
        reducedMotion: true,
      );
      await tester.pumpAndSettle();
      expect(
        _differentPixels(backdrop, await _capture(tester)),
        0,
        reason: 'idle navigation and menu controls must not add opaque faces',
      );
      final childElement = tester.element(find.byKey(content.key!));
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      expect(tester.element(find.byKey(content.key!)), same(childElement));
      expect(
        _differentPixels(backdrop, await _capture(tester)),
        greaterThan(20),
        reason: 'keyboard focus remains visible on fully transparent controls',
      );
      focus.unfocus();
      await tester.pumpAndSettle();
      expect(tester.element(find.byKey(content.key!)), same(childElement));
      expect(_differentPixels(backdrop, await _capture(tester)), 0);
      await _pumpHost(
        tester,
        host(
          const AppControlSurface(
            appearance: AppControlAppearance.flat,
            selected: true,
            child: content,
          ),
        ),
        theme: theme,
        reducedMotion: true,
      );
      await tester.pumpAndSettle();
      expect(
        _differentPixels(backdrop, await _capture(tester)),
        greaterThan(20),
      );
      await _pumpHost(
        tester,
        host(
          TextButton(
            onPressed: () {},
            style: TextButton.styleFrom(backgroundColor: Colors.transparent),
            child: content,
          ),
        ),
        theme: theme,
        reducedMotion: true,
      );
      await tester.pumpAndSettle();
      expect(
        _differentPixels(backdrop, await _capture(tester)),
        0,
        reason: 'a transparent Material override must remain transparent',
      );
    }
  });

  testWidgets(
    'AppControl routes gestures and focus without changing child dimensions',
    (tester) async {
      var taps = 0;
      var longPresses = 0;
      final hoverStates = <bool>[];
      final focusStates = <bool>[];
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await _pumpHost(
        tester,
        AppControl(
          key: const ValueKey<String>('custom-app-control'),
          focusNode: focusNode,
          borderRadius: BorderRadius.circular(8),
          color: const Color(0xFF00897B),
          onTap: () => taps++,
          onLongPress: () => longPresses++,
          onHover: hoverStates.add,
          onFocusChange: focusStates.add,
          child: const SizedBox(
            key: ValueKey<String>('custom-app-control-child'),
            width: 136,
            height: 40,
            child: Center(child: Text('Custom')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.getSize(
          find.byKey(const ValueKey<String>('custom-app-control-child')),
        ),
        const Size(136, 40),
      );
      expect(
        tester.getSize(
          find.byKey(const ValueKey<String>('custom-app-control')),
        ),
        const Size(136, 40),
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('custom-app-control')),
      );
      expect(taps, 1);
      await tester.longPress(
        find.byKey(const ValueKey<String>('custom-app-control')),
      );
      expect(longPresses, 1);

      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(
        tester.getCenter(
          find.byKey(const ValueKey<String>('custom-app-control')),
        ),
      );
      await tester.pump();
      await mouse.moveTo(const Offset(700, 650));
      await tester.pump();
      await mouse.removePointer();
      expect(hoverStates, contains(true));
      expect(hoverStates, contains(false));

      focusNode.requestFocus();
      await tester.pump();
      expect(focusStates, contains(true));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(taps, greaterThanOrEqualTo(2));
      focusNode.unfocus();
      await tester.pump();
      expect(focusStates, contains(false));
    },
  );
}
