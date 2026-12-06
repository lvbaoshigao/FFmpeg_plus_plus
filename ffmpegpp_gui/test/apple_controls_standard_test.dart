import 'dart:ui' show Tristate;

import 'package:ffmpegpp_gui/models/node_picker_options.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/theme/app_control_style.dart';
import 'package:ffmpegpp_gui/theme/app_design_tokens.dart';
import 'package:ffmpegpp_gui/widgets/app_date_time_picker.dart';
import 'package:ffmpegpp_gui/widgets/app_dropdown.dart';
import 'package:ffmpegpp_gui/widgets/app_slider.dart';
import 'package:ffmpegpp_gui/widgets/app_switch.dart';
import 'package:ffmpegpp_gui/widgets/node_category_filter.dart';
import 'package:ffmpegpp_gui/widgets/option_menu_bar.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/editor_kit.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/media_step_editor_controls.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassSegmentedControl;
import 'package:material_ui/material_ui.dart';

Widget _host(
  Widget child, {
  double width = 320,
  double textScale = 1,
  bool highContrast = false,
  bool reducedMotion = false,
  Brightness brightness = Brightness.light,
}) {
  final scheme = AppDesignTokens.applySurfaces(
    ColorScheme.fromSeed(
      seedColor: const Color(0xFF005BC0),
      brightness: brightness,
    ),
  );
  return MaterialApp(
    key: UniqueKey(),
    theme: ThemeData(
      colorScheme: scheme,
      switchTheme: appSwitchThemeFor(scheme),
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
        highContrast: highContrast,
        disableAnimations: reducedMotion,
      ),
      child: child!,
    ),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: width, child: child),
      ),
    ),
  );
}

void main() {
  setUp(() => debugIsMobilePlatformOverride = false);
  tearDown(() => debugIsMobilePlatformOverride = null);

  testWidgets(
    'native switch retains disabled semantics and keyboard activation',
    (tester) async {
      final handle = tester.ensureSemantics();
      try {
        final changes = <bool>[];
        await tester.pumpWidget(
          _host(const Switch(value: false, onChanged: null)),
        );
        final disabled = tester.getSemantics(find.byType(Switch));
        expect(disabled.flagsCollection.isEnabled, Tristate.isFalse);
        await tester.tap(find.byType(Switch));
        await tester.pump();
        expect(changes, isEmpty);
        expect(
          tester.getSize(find.byType(Switch)).height,
          greaterThanOrEqualTo(44),
        );

        await tester.pumpWidget(
          _host(Switch(value: false, onChanged: changes.add)),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(changes, [true]);
        expect(tester.takeException(), isNull);
      } finally {
        handle.dispose();
      }
    },
  );

  testWidgets(
    'single slider commits the dragged value with delayed parent writes',
    (tester) async {
      final changes = <double>[];
      final commits = <double>[];
      await tester.pumpWidget(
        _host(
          AppSlider(
            value: 0.2,
            divisions: 10,
            label: 'Gain',
            onChanged: changes.add,
            onChangeEnd: commits.add,
          ),
        ),
      );
      final slider = find.byType(Slider);
      final rect = tester.getRect(slider);
      expect(rect.height, greaterThanOrEqualTo(44));
      final gesture = await tester.startGesture(
        Offset(rect.left + rect.width * 0.2, rect.center.dy),
      );
      await gesture.moveTo(
        Offset(rect.left + rect.width * 0.7, rect.center.dy),
      );
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(changes, isNotEmpty);
      expect(commits, [changes.last]);
      expect(commits.single, greaterThan(0.2));
      expect(tester.widget<Slider>(slider).value, changes.last);

      // Begin keyboard traversal from a fresh scope after the pointer drag.
      await tester.pumpWidget(
        _host(
          AppSlider(
            value: commits.first,
            divisions: 10,
            onChanged: changes.add,
            onChangeEnd: commits.add,
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(changes.last, greaterThan(commits.first));
      expect(find.byType(AppControlGroup), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'range slider keeps both handles and final value without parent echo',
    (tester) async {
      final changes = <RangeValues>[];
      final commits = <RangeValues>[];
      await tester.pumpWidget(
        _host(
          AppRangeSlider(
            values: const RangeValues(0.2, 0.8),
            divisions: 10,
            onChanged: changes.add,
            onChangeEnd: commits.add,
          ),
        ),
      );
      final range = find.byType(RangeSlider);
      final rect = tester.getRect(range);
      final gesture = await tester.startGesture(
        Offset(rect.left + rect.width * 0.2, rect.center.dy),
      );
      await gesture.moveTo(
        Offset(rect.left + rect.width * 0.4, rect.center.dy),
      );
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(changes, isNotEmpty);
      expect(commits, [changes.last]);
      expect(tester.widget<RangeSlider>(range).values, changes.last);
      expect(changes.last.start, greaterThan(0.2));
      expect(changes.last.end, 0.8);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tracks stay opaque and have stronger high contrast boundaries', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      for (final highContrast in [false, true]) {
        await tester.pumpWidget(
          _host(
            const AppTrackGlass(height: 16),
            brightness: brightness,
            highContrast: highContrast,
          ),
        );
        final box = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byType(AppTrackGlass),
            matching: find.byType(DecoratedBox),
          ),
        );
        final decoration = box.decoration as BoxDecoration;
        expect(decoration.color, AppDesignTokens.input(brightness));
        expect(decoration.color!.a, 1);
        expect(decoration.border!.top.width, highContrast ? 1.5 : 0.75);
        expect(find.byType(BackdropFilter), findsNothing);
      }
    }
  });

  testWidgets('editor dropdown with no callback stays disabled and named', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        _host(
          const EditorDropdown(
            label: 'Output codec',
            value: 'copy',
            items: [('copy', 'Keep original')],
          ),
        ),
      );
      expect(
        tester
            .widget<AppDropdown<String>>(find.byType(AppDropdown<String>))
            .onChanged,
        isNull,
      );
      final menu = find.byType(OptionMenuBar<String>);
      final semantics = tester.getSemantics(menu);
      expect(semantics.flagsCollection.isEnabled, Tristate.isFalse);
      expect(semantics.label, contains('Output codec'));
      await tester.tap(find.text('Keep original'));
      await tester.pumpAndSettle();
      expect(find.byType(ListView), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      handle.dispose();
    }
  });

  testWidgets('mobile dropdown category and action menu retain touch targets', (
    tester,
  ) async {
    debugIsMobilePlatformOverride = true;
    await tester.pumpWidget(
      _host(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppDropdown<int>(
              value: 1,
              height: 28,
              items: const [
                AppDropdownItem(1, 'One'),
                AppDropdownItem(2, 'Two'),
              ],
              onChanged: (_) {},
            ),
            NodeCategoryFilter(
              categories: const [NodePickerCategory.video],
              value: NodePickerCategory.video,
              isZh: false,
              onChanged: (_) {},
            ),
            ScaleMenuButton<int>(
              icon: Icons.more_horiz,
              tooltip: 'Actions',
              size: 24,
              items: const [OptionItem(1, 'Copy')],
              onSelected: (_) {},
            ),
          ],
        ),
      ),
    );
    final trigger = find.descendant(
      of: find.byType(OptionMenuBar<int>),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(trigger).height, greaterThanOrEqualTo(44));
    expect(
      tester.getSize(find.byType(ChoiceChip)).height,
      greaterThanOrEqualTo(44),
    );
    final action = find.descendant(
      of: find.byType(ScaleMenuButton<int>),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(action).shortestSide, greaterThanOrEqualTo(44));
    expect(tester.takeException(), isNull);
  });

  testWidgets('plain short choices use the library segmented control', (
    tester,
  ) async {
    final changes = <int>[];
    await tester.pumpWidget(
      _host(
        OptionMenuBar<int>(
          value: 1,
          expandable: false,
          items: const [OptionItem(1, 'One'), OptionItem(2, 'Two')],
          onChanged: changes.add,
        ),
      ),
    );
    expect(find.byType(GlassSegmentedControl), findsOneWidget);
    final rect = tester.getRect(find.byType(GlassSegmentedControl));
    await tester.tapAt(Offset(rect.left + rect.width * 0.75, rect.center.dy));
    await tester.pumpAndSettle();
    expect(changes, [2]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'long segmented choices wrap at large text without glass motion',
    (tester) async {
      final changes = <int>[];
      const second = 'Keep the original audio stream';
      await tester.pumpWidget(
        _host(
          OptionMenuBar<int>(
            value: 1,
            expandable: false,
            items: const [
              OptionItem(1, 'Create a separate audio track'),
              OptionItem(2, second),
            ],
            onChanged: changes.add,
          ),
          width: 220,
          textScale: 2,
          highContrast: true,
          reducedMotion: true,
        ),
      );
      expect(find.byType(GlassSegmentedControl), findsNothing);
      final paragraph = tester.renderObject<RenderParagraph>(find.text(second));
      expect(paragraph.didExceedMaxLines, isFalse);
      await tester.tap(find.text(second));
      await tester.pump();
      expect(changes, [2]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('numeric ranges reflow and reject non-finite input drafts', (
    tester,
  ) async {
    final values = <num>[];
    await tester.pumpWidget(
      _host(
        NumberRangeFields(
          minLabel: 'Minimum duration',
          maxLabel: 'Maximum duration',
          minText: '-1.5',
          maxText: '20',
          onMinChanged: values.add,
          onMaxChanged: values.add,
        ),
        width: 260,
        textScale: 2,
      ),
    );
    final fields = find.byType(TextFormField);
    final first = tester.getRect(fields.first);
    final second = tester.getRect(fields.last);
    expect(second.top, greaterThan(first.bottom));
    expect(first.height, greaterThanOrEqualTo(44));
    await tester.enterText(fields.first, 'NaN');
    expect(values, isEmpty);
    await tester.enterText(fields.first, '-2.5');
    expect(values, [-2.5]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long slider labels reflow even with the legacy compact API', (
    tester,
  ) async {
    const label = 'Preserve the original video frame rate: 29.97 fps';
    await tester.pumpWidget(
      _host(
        LabeledSlider(
          text: label,
          value: 0.3,
          min: 0,
          max: 1,
          onChanged: (_) {},
        ),
        width: 230,
        textScale: 2,
      ),
    );
    final text = tester.getRect(find.text(label));
    final slider = tester.getRect(find.byType(AppSlider));
    expect(slider.top, greaterThanOrEqualTo(text.bottom));
    expect(
      tester.renderObject<RenderParagraph>(find.text(label)).didExceedMaxLines,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('numeric editor keeps invalid drafts and gives readable errors', (
    tester,
  ) async {
    final values = <num>[];
    await tester.pumpWidget(
      _host(
        EditorNumberField(
          label: 'Gain',
          value: 1,
          min: -20,
          max: 20,
          onChanged: values.add,
          helper: 'Enter an exact value for this audio adjustment.',
          isZh: false,
        ),
        width: 240,
        textScale: 2,
      ),
    );
    await tester.enterText(find.byType(TextField), '-');
    await tester.pump();
    expect(values, isEmpty);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '-',
    );
    expect(find.text('Enter a value from -20 to 20.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '-3.5');
    await tester.pump();
    expect(values, [-3.5]);
    expect(find.text('Enter a value from -20 to 20.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reduced motion pickers preserve native modes and opaque surfaces',
    (tester) async {
      for (final date in [true, false]) {
        await tester.pumpWidget(
          _host(
            Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  if (date) {
                    await showAppDatePicker(
                      context: context,
                      initialDate: DateTime(2026, 6, 1),
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2030),
                    );
                  } else {
                    await showAppTimePicker(
                      context: context,
                      initialTime: const TimeOfDay(hour: 10, minute: 30),
                      initialEntryMode: TimePickerEntryMode.input,
                    );
                  }
                },
                child: const Text('Choose'),
              ),
            ),
            reducedMotion: true,
            highContrast: true,
          ),
        );
        await tester.tap(find.text('Choose'));
        await tester.pump();
        final picker = date
            ? find.byType(DatePickerDialog)
            : find.byType(TimePickerDialog);
        expect(picker, findsOneWidget);
        final theme = Theme.of(tester.element(picker));
        expect(
          date
              ? theme.datePickerTheme.backgroundColor
              : theme.timePickerTheme.backgroundColor,
          AppDesignTokens.content(Brightness.light),
        );
        if (!date) {
          expect(
            tester.widget<TimePickerDialog>(picker).initialEntryMode,
            TimePickerEntryMode.input,
          );
        }
        await tester.tap(find.text('Cancel'));
        await tester.pump();
        expect(picker, findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets('paired editor fields retain invalid drafts across reflow', (
    tester,
  ) async {
    final width = ValueNotifier<double>(500);
    addTearDown(width.dispose);
    await tester.pumpWidget(
      _host(
        ValueListenableBuilder<double>(
          valueListenable: width,
          builder: (context, value, _) => Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: value,
              child: EditorFieldPair(
                first: EditorNumberField(
                  label: 'First gain',
                  value: 1,
                  min: -20,
                  max: 20,
                  isZh: false,
                  onChanged: (_) {},
                ),
                second: EditorNumberField(
                  label: 'Second gain',
                  value: 2,
                  min: -20,
                  max: 20,
                  isZh: false,
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
        width: 500,
      ),
    );
    await tester.enterText(find.byType(TextField).first, '-');
    await tester.pump();
    final original = tester.element(find.byType(TextField).first);
    width.value = 240;
    await tester.pump();
    expect(tester.element(find.byType(TextField).first), same(original));
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      '-',
    );
    final first = tester.getRect(find.byType(TextField).first);
    final second = tester.getRect(find.byType(TextField).last);
    expect(second.top, greaterThan(first.bottom));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'mobile menu auxiliary text is legible and measured at its real size',
    (tester) async {
      debugIsMobilePlatformOverride = true;
      for (final brightness in Brightness.values) {
        await tester.pumpWidget(
          _host(
            OptionMenuBar<int>(
              value: 1,
              items: const [
                OptionItem(1, 'H.264', subtitle: 'Fast', groupLabel: 'Video'),
                OptionItem(2, 'AAC', subtitle: 'Clear', groupLabel: 'Audio'),
              ],
              searchable: true,
              searchHint: 'Search codecs',
              onChanged: (_) {},
            ),
            width: 260,
            textScale: 2,
            brightness: brightness,
            highContrast: true,
            reducedMotion: true,
          ),
        );
        await tester.tap(find.text('H.264'));
        await tester.pumpAndSettle();
        for (final label in ['Fast', 'Clear', 'Video', 'Audio']) {
          final finder = find.text(label);
          expect(finder, findsOneWidget);
          final widget = tester.widget<Text>(finder);
          expect(widget.style!.fontSize, greaterThanOrEqualTo(11));
          expect(
            tester.renderObject<RenderParagraph>(finder).didExceedMaxLines,
            isFalse,
          );
          final row = tester.getRect(finder);
          final list = tester.getRect(find.byType(ListView));
          expect(row.left, greaterThanOrEqualTo(list.left));
          expect(row.right, lessThanOrEqualTo(list.right));
        }
        final field = tester.widget<TextField>(find.byType(TextField));
        final hint = field.decoration!.hintStyle!.color!;
        final fill = field.decoration!.fillColor!;
        final first = hint.computeLuminance();
        final second = fill.computeLuminance();
        final contrast = first > second
            ? (first + 0.05) / (second + 0.05)
            : (second + 0.05) / (first + 0.05);
        expect(contrast, greaterThanOrEqualTo(4.5));
        expect(tester.takeException(), isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }
    },
  );
}
