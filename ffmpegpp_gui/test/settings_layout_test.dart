import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/ai_settings_mobile.dart';
import 'package:ffmpegpp_gui/pages/settings_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_strings.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_dropdown.dart';
import 'package:ffmpegpp_gui/widgets/app_icon.dart';
import 'package:ffmpegpp_gui/widgets/brand_logo.dart';
import 'package:ffmpegpp_gui/widgets/option_menu_bar.dart';
import 'package:ffmpegpp_gui/widgets/plugin_form.dart';
import 'package:ffmpegpp_gui/widgets/settings_control_row.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/av_process_step_editor.dart';
import 'package:ffmpegpp_gui/widgets/tabler_icon.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _SettingsState extends AppState {
  @override
  Future<void> updateConfig(AppConfig Function(AppConfig) transform) async {
    transform(config);
    notifyListeners();
  }
}

final _captureDirectory = Platform.environment['FFMPEGPP_UI_CAPTURE_DIR'];
final _captureFont = Platform.environment['FFMPEGPP_UI_FONT_PATH'];
const _captureKey = ValueKey('settings-layout-capture');

ThemeData _theme(Brightness brightness) {
  final theme = brightness == Brightness.dark
      ? AppTheme.dark()
      : AppTheme.light();
  if (_captureFont == null) return theme;
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: 'SettingsVerification'),
    primaryTextTheme: theme.primaryTextTheme.apply(
      fontFamily: 'SettingsVerification',
    ),
  );
}

Future<void> _capture(WidgetTester tester, String name) async {
  final outputDirectory = _captureDirectory;
  if (outputDirectory == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final directory = await Directory(outputDirectory).create(recursive: true);
    await File('${directory.path}/$name')
        .writeAsBytes(bytes!.buffer.asUint8List());
  });
  await tester.pump();
}

Widget _harness(
  AppState state,
  Widget child, {
  double? width,
  double scale = 1,
  Brightness brightness = Brightness.light,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: _theme(brightness),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
      child: child!,
    ),
    home: Scaffold(
      body: Align(
        alignment: AlignmentDirectional.topStart,
        child: SizedBox(
          width: width,
          child: RepaintBoundary(
            key: _captureKey,
            child: ColoredBox(
              color: _theme(brightness).scaffoldBackgroundColor,
              child: child,
            ),
          ),
        ),
      ),
    ),
  ),
);

const _sections = [
  'general',
  'appearance',
  'processing',
  'editor',
  'ai',
  'advanced',
  'experimental',
  'about',
];

Finder _section(String id) => find.byKey(ValueKey('settings_section_$id'));

void _viewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

_SettingsState _state({bool mobile = false, String language = 'en'}) {
  debugIsMobilePlatformOverride = mobile;
  debugIsAndroidPlatformOverride = false;
  addTearDown(() {
    debugIsMobilePlatformOverride = null;
    debugIsAndroidPlatformOverride = null;
  });
  final state = _SettingsState();
  state.config
    ..language = language
    ..cardStyle = 'theme';
  addTearDown(state.dispose);
  return state;
}

void _expectOnlyNavigationArtwork(WidgetTester tester, Finder entry) {
  expect(
    find.descendant(of: entry, matching: find.byType(BrandLogo)),
    findsNothing,
  );
  final icons = tester.widgetList<AppIcon>(
    find.descendant(of: entry, matching: find.byType(AppIcon)),
  );
  expect(icons.map((icon) => icon.icon), [Icons.chevron_right]);
}

void main() {
  testWidgets('language settings omit extension shortcuts', (tester) async {
    _viewport(tester, const Size(1200, 800));
    final state = _state();
    await tester.pumpWidget(_harness(state, const SettingsPage()));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _section('general'), matching: find.text('Language')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings_language_menu')),
      findsOneWidget,
    );
    expect(find.text(AppStrings.en.extensionImports), findsNothing);
    expect(
      find.byKey(const ValueKey('settings_manage_extensions')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('settings_manage_language_packs')),
      findsNothing,
    );
    await _capture(tester, 'settings-language-1200-en-light.png');

    await tester.tap(_section('appearance'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings_import_theme_pack')),
      findsNothing,
    );
    expect(find.text('Manage plugins / import extensions'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'canvas color can be changed in ${brightness.name} appearance',
      (tester) async {
        _viewport(tester, const Size(1200, 900));
        final state = _state();
        await tester.pumpWidget(
          _harness(state, const SettingsPage(), brightness: brightness),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'canvas');
        await tester.pumpAndSettle();
        final picker = find.byKey(const ValueKey('settings_canvas_background'));
        await tester.ensureVisible(picker);
        for (final entry in const {
          'Gray': 'gray',
          'White': 'white',
          'Black': 'black',
          'Transparent': 'global',
        }.entries) {
          await tester.tap(picker);
          await tester.pumpAndSettle();
          await tester.tap(find.text(entry.key).last);
          await tester.pumpAndSettle();
          expect(state.config.canvasBg, entry.value);
          expect(
            tester.widget<OptionMenuBar<String>>(picker).value,
            entry.value,
          );
        }
        await _capture(
          tester,
          'settings-canvas-1200-en-${brightness.name}.png',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  setUpAll(() async {
    final fontPath = _captureFont;
    if (fontPath == null) return;
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    final loader = FontLoader('SettingsVerification')
      ..addFont(File(fontPath).readAsBytes().then(ByteData.sublistView));
    await loader.load();
  });

  for (final scenario in [
    (width: 320.0, height: 760.0, scale: 1.0, language: 'zh', dark: false),
    (width: 375.0, height: 760.0, scale: 2.0, language: 'en', dark: true),
    (width: 650.0, height: 375.0, scale: 1.0, language: 'en', dark: false),
  ]) {
    testWidgets(
      'compact categories stay in one row at ${scenario.width} / ${scenario.scale}x in a wide window',
      (tester) async {
        _viewport(tester, Size(1200, scenario.height));
        final state = _state(language: scenario.language);
        await tester.pumpWidget(
          _harness(
            state,
            const SettingsPage(),
            width: scenario.width,
            scale: scenario.scale,
            brightness: scenario.dark ? Brightness.dark : Brightness.light,
          ),
        );
        await tester.pumpAndSettle();

        final navigation = find.byKey(
          const ValueKey('settings_compact_navigation'),
        );
        expect(navigation, findsOneWidget);
        final rects = [
          for (final id in _sections) tester.getRect(_section(id)),
        ];
        for (final rect in rects) {
          expect(rect.top, closeTo(rects.first.top, 0.01));
          expect(rect.height, greaterThanOrEqualTo(44));
        }
        expect(
          tester.getSize(navigation).height,
          lessThanOrEqualTo(rects.first.height + 20),
        );
        final scroller = tester.state<ScrollableState>(
          find
              .descendant(of: navigation, matching: find.byType(Scrollable))
              .first,
        );
        expect(scroller.axisDirection, AxisDirection.right);
        expect(scroller.position.maxScrollExtent, greaterThan(0));

        await tester.ensureVisible(_section('appearance'));
        await tester.pumpAndSettle();
        expect(_section('appearance').hitTestable(), findsOneWidget);
        await tester.tap(_section('appearance'));
        await tester.pumpAndSettle();
        final pane = find.byKey(const ValueKey('pane_appearance'));
        expect(pane, findsOneWidget);
        final heading = find.descendant(
          of: pane,
          matching: find.text(AppStrings.of(scenario.language).secAppearance),
        );
        expect(heading, findsOneWidget);
        expect(
          tester.getSize(heading).height,
          lessThan(15 * scenario.scale * 1.8),
        );
        expect(tester.takeException(), isNull);
        await _capture(
          tester,
          'settings-compact-${scenario.width.toInt()}-${scenario.language}-${scenario.scale}x.png',
        );
        await tester.ensureVisible(_section('about'));
        await tester.pumpAndSettle();
        expect(_section('about').hitTestable(), findsOneWidget);
        await tester.tap(_section('about'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pane_about')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'selected category and detail survive compact and expanded resizing',
    (tester) async {
      _viewport(tester, const Size(1100, 800));
      final state = _state();
      final width = ValueNotifier<double>(1100);
      addTearDown(width.dispose);
      await tester.pumpWidget(
        _harness(
          state,
          ValueListenableBuilder<double>(
            valueListenable: width,
            builder: (context, value, child) =>
                SizedBox(width: value, child: child),
            child: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(_section('about'));
      await tester.pumpAndSettle();
      final detail = tester.element(find.byKey(const ValueKey('pane_about')));
      width.value = 375;
      await tester.pumpAndSettle();
      expect(
        tester.element(find.byKey(const ValueKey('pane_about'))),
        same(detail),
      );
      expect(_section('about').hitTestable(), findsOneWidget);
      width.value = 1100;
      await tester.pumpAndSettle();
      expect(
        tester.element(find.byKey(const ValueKey('pane_about'))),
        same(detail),
      );
      expect(
        find.byKey(const ValueKey('settings_compact_navigation')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('mobile setting descriptions use Tabler SVG leading artwork', (
    tester,
  ) async {
    _viewport(tester, const Size(375, 812));
    final state = _state(mobile: true);
    state.config.fontFamily = 'Imported font';
    await tester.pumpWidget(_harness(state, const SettingsPage()));
    await tester.pumpAndSettle();
    final languageIcon = find.byWidgetPredicate(
      (widget) => widget is AppIcon && widget.icon == Icons.translate,
    );
    expect(languageIcon, findsOneWidget);
    expect(
      find.descendant(of: languageIcon, matching: find.byType(TablerIcon)),
      findsOneWidget,
    );
    for (final icon in [
      Icons.brightness_6_outlined,
      Icons.wallpaper_outlined,
      Icons.text_fields,
    ]) {
      final artwork = find.byWidgetPredicate(
        (widget) => widget is AppIcon && widget.icon == icon,
      );
      expect(artwork, findsOneWidget);
      expect(
        find.descendant(of: artwork, matching: find.byType(TablerIcon)),
        findsOneWidget,
      );
    }
    expect(tester.takeException(), isNull);
    await _capture(tester, 'settings-mobile-375-en-light.png');
    await tester.tap(find.text(AppStrings.en.font, findRichText: true));
    await tester.pumpAndSettle();
    final systemFont = find.ancestor(
      of: find.text('System font (default)'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: systemFont, matching: find.byType(TablerIcon)),
      findsWidgets,
    );
    await tester.tap(systemFont);
    await tester.pumpAndSettle();
    expect(state.config.fontFamily, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'settings control keeps SVG artwork and reflows at enlarged text',
    (tester) async {
      _viewport(tester, const Size(320, 650));
      final state = _state();
      var taps = 0;
      await tester.pumpWidget(
        _harness(
          state,
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SettingsControlRow(
              title: 'Long setting label with readable description',
              description: 'A detailed explanation that remains readable at enlarged text sizes.',
              icon: Icons.settings_outlined,
              control: OutlinedButton(
                onPressed: () => taps++,
                child: const Text('Choose'),
              ),
            ),
          ),
          scale: 2,
          brightness: Brightness.dark,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TablerIcon), findsOneWidget);
      final label = find.text('Long setting label with readable description');
      final control = find.byType(OutlinedButton);
      expect(
        tester.getRect(control).top,
        greaterThan(tester.getRect(label).bottom),
      );
      await tester.ensureVisible(control);
      await tester.tap(control);
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop AI overview leaves provider names without decorative logos',
    (tester) async {
      _viewport(tester, const Size(1200, 900));
      final state = _state();
      state.config.aiProfiles = [
        AiProfile(id: 'openai', name: 'OpenAI', model: 'gpt-4o'),
      ];
      state.config.activeAiProfileId = 'openai';
      await tester.pumpWidget(
        _harness(
          state,
          Builder(
            builder: (context) =>
                SingleChildScrollView(child: aiSettingsContent(context, state)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final provider = find.byKey(const ValueKey('desktop_provider_openai'));
      expect(provider, findsOneWidget);
      _expectOnlyNavigationArtwork(tester, provider);
      expect(
        tester.getRect(find.text('OpenAI')).left -
            tester.getRect(provider).left,
        closeTo(12, 1),
      );
      await _capture(tester, 'settings-ai-overview-1200-en-light.png');
      await tester.tap(provider);
      await tester.pumpAndSettle();
      expect(find.byType(MobileAiProviderDetailPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final mobile in [true, false]) {
    testWidgets(
      'provider browser removes identity icons and keeps entry navigation, mobile=$mobile',
      (tester) async {
        _viewport(
          tester,
          mobile ? const Size(375, 900) : const Size(1200, 900),
        );
        final state = _state(mobile: mobile);
        state.config.aiProfiles = [
          AiProfile(id: 'custom', name: 'My OpenAI relay', model: 'gpt-4o'),
        ];
        state.config.activeAiProfileId = 'custom';
        await tester.pumpWidget(
          _harness(
            state,
            MobileAiProvidersPage(state: state),
            scale: mobile ? 2 : 1,
          ),
        );
        await tester.pumpAndSettle();
        final provider = find.byKey(
          ValueKey(mobile ? 'ai_provider_row_custom' : 'custom||false'),
        );
        await tester.ensureVisible(provider);
        await tester.pumpAndSettle();
        expect(provider, findsOneWidget);
        _expectOnlyNavigationArtwork(tester, provider);
        expect(find.text(AppStrings.en.aiProviderCurrent), findsWidgets);
        expect(tester.takeException(), isNull);
        await _capture(
          tester,
          'settings-ai-providers-${mobile ? 375 : 1200}-en-${mobile ? 2 : 1}x.png',
        );
        await tester.tap(provider);
        await tester.pumpAndSettle();
        expect(find.byType(MobileAiProviderDetailPage), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  group('Dropdown interaction', () {
    const options = [
      OptionItem('a', 'Alpha'),
      OptionItem('b', 'Beta'),
      OptionItem('c', 'Gamma'),
    ];

    Widget host(Widget menu) => MaterialApp(
      home: Scaffold(body: Center(child: menu)),
    );

    Widget menu(
      List<String> changes, {
      String value = 'b',
      bool searchable = false,
      List<OptionItem<String>> items = options,
    }) => host(
      OptionMenuBar<String>(
        items: items,
        value: value,
        searchable: searchable,
        onChanged: changes.add,
      ),
    );

    final trigger = find.byKey(const ValueKey('app-menu-trigger'));
    final panel = find.byKey(const ValueKey('app-menu-panel'));
    Finder choice(String id) => find.byKey(ValueKey('app-menu-choice-$id'));

    Future<void> open(WidgetTester tester, Widget menu) async {
      await tester.pumpWidget(menu);
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
    }

    testWidgets('clearing a long search reveals the current choice', (
      tester,
    ) async {
      final changes = <String>[];
      final items = List.generate(28, (n) => OptionItem('$n', 'Model $n'));
      await open(
        tester,
        menu(changes, searchable: true, items: items, value: '23'),
      );
      await tester.enterText(find.byType(TextField), 'Model 1');
      await tester.pumpAndSettle();
      expect(choice('23'), findsNothing);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(choice('23').hitTestable(), findsOneWidget);
      expect(changes, isEmpty);
    });

    testWidgets('empty options dismiss the dropdown and release the barrier', (
      tester,
    ) async {
      final changes = <String>[];
      await open(tester, menu(changes));
      await tester.pumpWidget(menu(changes, items: const []));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      await open(tester, menu(changes));
      await tester.tap(choice('c'));
      await tester.pumpAndSettle();
      expect(changes, ['c']);
    });

    testWidgets('a one-option plugin can repair an obsolete selection', (
      tester,
    ) async {
      final changes = <Map<String, dynamic>>[];
      final validity = <bool>[];
      await open(
        tester,
        host(
          PluginForm(
            fields: const [
              {
                'type': 'select',
                'key': 'mode',
                'label': 'Mode',
                'options': ['new'],
                'default': 'new',
              },
            ],
            values: const {'mode': 'old'},
            onChanged: changes.add,
            onValidityChanged: validity.add,
          ),
        ),
      );
      expect(validity, [false]);
      await tester.tap(choice('new'));
      await tester.pumpAndSettle();
      expect(validity, [false, true]);
      expect(changes, [
        {'mode': 'new'},
      ]);
    });

    for (final source in ['codec', 'GPU']) {
      testWidgets('$source change saves the adjusted CRF in the same edit', (
        tester,
      ) async {
        final direct = source == 'codec';
        final params = <String, dynamic>{
          'gpu': direct ? 'CPU' : 'NVIDIA',
          'video_codec': direct ? 'libvpx-vp9' : 'av1_nvenc',
          'rate_mode': 'crf',
          'crf': direct ? 60 : 60.0,
        };
        final saved = <Map<String, dynamic>>[];
        await tester.pumpWidget(
          host(
            SingleChildScrollView(
              child: AvProcessStepEditor(
                params: params,
                onChanged: () => saved.add(Map.of(params)),
              ),
            ),
          ),
        );
        await tester.tap(find.text(direct ? 'VP9' : 'NVIDIA'));
        await tester.pumpAndSettle();
        await tester.tap(choice(direct ? 'libx264' : 'CPU'));
        await tester.pumpAndSettle();
        expect(saved.single['gpu'], 'CPU');
        expect(saved.single['video_codec'], 'libx264');
        expect(saved.single['crf'], 51);
        expect(find.text('CRF: 51'), findsOneWidget);
      });
    }

    for (final clear in ['button', 'backspace', 'separators']) {
      testWidgets(
        'submitting a search cleared via $clear keeps the current value',
        (tester) async {
          final changes = <String>[];
          await open(tester, menu(changes, searchable: true));
          await tester.enterText(find.byType(TextField), 'Gamma');
          await tester.pumpAndSettle();
          expect(choice('b'), findsNothing);
          if (clear == 'button') {
            await tester.tap(find.byType(IconButton));
            await tester.pumpAndSettle();
            await tester.showKeyboard(find.byType(TextField));
          } else {
            await tester.enterText(
              find.byType(TextField),
              clear == 'backspace' ? '' : ' - ',
            );
          }
          await tester.pumpAndSettle();
          expect(choice('b'), findsOneWidget);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect(panel, findsNothing);
          expect(changes, isEmpty);
        },
      );
    }

    testWidgets('submitting a matching search still commits the result once', (
      tester,
    ) async {
      final changes = <String>[];
      await open(tester, menu(changes, searchable: true));
      await tester.enterText(find.byType(TextField), 'gam');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(changes, ['c']);
    });

    for (final refresh in ['remove', 'external value', 'same values']) {
      testWidgets('selection while closing handles a refresh with $refresh', (
        tester,
      ) async {
        final changes = <String>[];
        await open(tester, menu(changes));
        await tester.tap(choice('c'));
        await tester.pump();
        expect(changes, isEmpty);
        expect(panel, findsOneWidget);
        await tester.pumpWidget(
          menu(
            changes,
            items: refresh == 'remove'
                ? options.take(2).toList()
                : options.reversed.toList(),
            value: refresh == 'external value' ? 'a' : 'b',
          ),
        );
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        expect(changes, refresh == 'same values' ? ['c'] : isEmpty);
      });
    }

    testWidgets(
      'a dropdown can commit the displayed fallback for a stale value',
      (tester) async {
        final changes = <String>[];
        await open(
          tester,
          host(
            AppDropdown<String>(
              value: 'removed',
              items: const [
                AppDropdownItem('a', 'Alpha'),
                AppDropdownItem('b', 'Beta'),
              ],
              onChanged: changes.add,
            ),
          ),
        );
        expect(changes, isEmpty);
        expect(
          find.descendant(of: trigger, matching: find.text('Alpha')),
          findsOneWidget,
        );
        await tester.tap(choice('a'));
        await tester.pumpAndSettle();
        expect(changes, ['a']);
      },
    );
  });
}
