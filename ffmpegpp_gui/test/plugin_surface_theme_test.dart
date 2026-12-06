import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/plugins_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:ffmpegpp_gui/widgets/plugin_form.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _fields = <Map<String, dynamic>>[
  {
    'key': 'gain',
    'label': 'Gain',
    'type': 'number',
    'default': 1,
    'min': 0,
    'max': 4,
  },
  {'key': 'active', 'label': 'Active', 'type': 'boolean', 'default': true},
];

PluginManifest _manifest({bool icon = false}) => PluginManifest.fromJson({
  'format_version': 1,
  'id': 'org.example.surface',
  'api_version': 1,
  'app_version': '>=6.0.0-beta2 <7.0.0',
  'module': 'plugin.wasm',
  'Basic_info': {
    'Name': 'Surface plugin',
    'Version': '1.0.0',
    'IsPreview': false,
    'Summary': 'A readable introduction over the selected card material.',
    if (icon) 'Icon': 'assets/icon.png',
  },
  'Node_info': [
    {
      'id': 'gain',
      'name': 'Audio gain',
      'fun': 'Adjust audio without changing the saved workflow.',
      'IsLogic': true,
      'IO': {'inputs': 1, 'outputs': 1},
      'input_types': ['audio'],
      'output_type': 'audio',
      'schema_version': 1,
      'fields': _fields,
    },
  ],
  'settings': {'schema_version': 1, 'fields': _fields},
});

class _SurfaceManager extends PluginManager {
  _SurfaceManager({this.icon})
    : record = InstalledPlugin(manifest: _manifest(icon: icon != null)),
      super(
        root: Directory.systemTemp,
        runtime: const UnavailablePluginRuntime(),
        appVersion: '6.0.0-beta2',
      );

  InstalledPlugin record;
  final Uint8List? icon;
  final nodeToggles = <bool>[];

  @override
  bool get featureEnabled => true;
  @override
  List<InstalledPlugin> get plugins => [record];
  @override
  InstalledPlugin? plugin(String id) =>
      id == record.manifest.id ? record : null;
  @override
  Future<Uint8List?> iconBytes(String id) async => icon;
  @override
  Map<String, dynamic> readSettings(String id) => {'gain': 1, 'active': true};

  @override
  Future<void> setNodeEnabled(
    String pluginId,
    String nodeId,
    bool enabled,
  ) async {
    nodeToggles.add(enabled);
    record = InstalledPlugin(
      manifest: record.manifest,
      enabledNodeIds: enabled ? {nodeId} : {},
    );
    notifyListeners();
  }
}

class _SurfaceState extends AppState {
  _SurfaceState(this.manager);
  final _SurfaceManager manager;
  final fixture = AppConfig()
    ..language = 'en'
    ..pluginsEnabled = true
    ..cardStyle = SurfaceStyle.gray
    ..menuStyle = SurfaceStyle.gray
    ..pillStyle = SurfaceStyle.gray
    ..glassEffect = SurfaceStyle.blur;

  @override
  AppConfig get config => fixture;
  @override
  PluginManager? get plugins => manager;
}

Widget _host(
  _SurfaceState state,
  ThemeData theme, {
  bool reducedMotion = true,
  bool highContrast = false,
  double textScale = 1,
  double dpr = 1,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: theme,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: reducedMotion,
        highContrast: highContrast,
        textScaler: TextScaler.linear(textScale),
        devicePixelRatio: dpr,
      ),
      child: child!,
    ),
    // Deliberately no wallpaper scope: glass must also work on a plain page.
    home: const Scaffold(body: PluginsPage()),
  ),
);

Future<void> _mount(
  WidgetTester tester,
  _SurfaceState state,
  ThemeData theme, {
  bool reducedMotion = true,
  bool highContrast = false,
  double textScale = 1,
  double dpr = 1,
  Size size = const Size(1000, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    state.manager.dispose();
  });
  await tester.pumpWidget(
    _host(
      state,
      theme,
      reducedMotion: reducedMotion,
      highContrast: highContrast,
      textScale: textScale,
      dpr: dpr,
    ),
  );
  await tester.pumpAndSettle();
}

Color _dialogTint(WidgetTester tester) =>
    (tester
                .widget<DecoratedBox>(
                  find.byKey(const ValueKey('plugin_dialog_tint')),
                )
                .decoration
            as ShapeDecoration)
        .color!;

BackdropFilter _dialogBackdrop(WidgetTester tester) =>
    tester.widget<BackdropFilter>(
      find.byKey(const ValueKey('plugin_dialog_backdrop')),
    );

double _contrast(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  return a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
}

void main() {
  setUp(() => debugIsMobilePlatformOverride = false);
  tearDown(() => debugIsMobilePlatformOverride = null);

  for (final brightness in Brightness.values) {
    final theme = brightness == Brightness.dark
        ? AppTheme.dark()
        : AppTheme.light();
    for (final style in [...SurfaceStyle.all, 'none']) {
      testWidgets('plugin inset preserves $brightness $style card preference', (
        tester,
      ) async {
        final state = _SurfaceState(_SurfaceManager())
          ..fixture.cardStyle = style;
        await _mount(tester, state, theme);
        final card = tester.widget<AppCard>(
          find.byKey(const ValueKey('plugin_org.example.surface')),
        );
        expect(card.style, style);
        expect(card.surfaceStyle, GlassSurfaceStyle.solid);
        final panel = tester.widget<Container>(
          find.byKey(const ValueKey('plugin_summary_panel')),
        );
        final panelContext = tester.element(
          find.byKey(const ValueKey('plugin_summary_panel')),
        );
        expect(
          glass.InheritedGlassSurfaceStyle.maybeOf(panelContext),
          glass.GlassSurfaceStyle.solid,
        );
        final parentSurface = tester.widget<glass.GlassContainer>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('plugin_summary_panel')),
                matching: find.byType(glass.GlassContainer),
              )
              .first,
        );
        expect(parentSurface.color!.a, 1);
        final decoration = panel.decoration! as BoxDecoration;
        expect(decoration.color!.a, lessThan(0.1));
        expect(decoration.border, isNotNull);
        expect(
          decoration.color,
          theme.colorScheme.primary.withValues(
            alpha: brightness == Brightness.dark ? 0.065 : 0.045,
          ),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('node dialog samples behind a transparent $brightness shell', (
      tester,
    ) async {
      final manager = _SurfaceManager();
      final state = _SurfaceState(manager);
      await _mount(tester, state, theme, reducedMotion: false);
      await tester.tap(find.text('Configure nodes'));
      await tester.pumpAndSettle();
      final dialogContext = tester.element(find.byType(Dialog));
      expect(DialogTheme.of(dialogContext).backgroundColor, Colors.transparent);
      expect(_dialogBackdrop(tester).enabled, isTrue);
      final tint = _dialogTint(tester);
      expect(tint.a, lessThan(1));
      for (final background in [Colors.black, Colors.white]) {
        final surface = Color.alphaBlend(tint, background);
        expect(
          _contrast(theme.colorScheme.onSurface, surface),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(theme.colorScheme.onSurfaceVariant, surface),
          greaterThanOrEqualTo(4.5),
        );
      }
      final node = tester.widget<AppCard>(
        find.byKey(const ValueKey('plugin_node_card_org.example.surface_gain')),
      );
      expect(node.style, SurfaceStyle.gray);
      final toggle = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(Switch),
      );
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(manager.nodeToggles, [false]);
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'reduced-motion $brightness settings keep themed fields and nested dialogs',
      (tester) async {
        final state = _SurfaceState(_SurfaceManager());
        await _mount(tester, state, theme);
        await tester.tap(find.text('Plugin settings'));
        await tester.pumpAndSettle();
        expect(_dialogBackdrop(tester).enabled, isFalse);
        expect(_dialogTint(tester).a, lessThan(1));
        final formContext = tester.element(find.byType(PluginForm));
        expect(
          DialogTheme.of(formContext).backgroundColor,
          theme.dialogTheme.backgroundColor,
        );
        final input = tester.widget<TextField>(
          find.byKey(const ValueKey('plugin_field_gain')),
        );
        final decoration = input.decoration!.applyDefaults(
          theme.inputDecorationTheme,
        );
        expect(decoration.border, theme.inputDecorationTheme.border);
        expect(decoration.fillColor, theme.inputDecorationTheme.fillColor);
        expect(
          decoration.focusedErrorBorder,
          theme.inputDecorationTheme.focusedErrorBorder,
        );
        await tester.enterText(
          find.byKey(const ValueKey('plugin_field_gain')),
          '9',
        );
        await tester.pumpAndSettle();
        final save = tester.widget<FilledButton>(
          find.byKey(const ValueKey('plugin_settings_save')),
        );
        expect(save.onPressed, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final fallback in [
    'none',
    'theme',
    'gray',
    'solid',
    'contrast',
    'motion',
  ]) {
    testWidgets('plugin modal keeps the $fallback compatibility path', (
      tester,
    ) async {
      final state = _SurfaceState(_SurfaceManager());
      if (fallback == 'solid') {
        state.fixture.settingsGlassMode = 'solid';
      } else if (fallback == 'motion') {
        state.fixture.disableAnimations = true;
      } else if (fallback != 'contrast') {
        state.fixture.glassEffect = fallback;
      }
      await _mount(
        tester,
        state,
        AppTheme.dark(),
        reducedMotion: false,
        highContrast: fallback == 'contrast',
      );
      await tester.tap(find.text('Configure nodes'));
      await tester.pumpAndSettle();
      expect(_dialogBackdrop(tester).enabled, isFalse);
      expect(_dialogTint(tester).a, fallback == 'motion' ? lessThan(1) : 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('narrow large-text plugin dialog keeps controls reachable', (
    tester,
  ) async {
    debugIsMobilePlatformOverride = true;
    await _mount(
      tester,
      _SurfaceState(_SurfaceManager()),
      AppTheme.light(),
      textScale: 1.5,
      size: const Size(320, 760),
    );
    await tester.ensureVisible(find.text('Configure nodes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Configure nodes'));
    await tester.pumpAndSettle();
    final close = find.widgetWithText(TextButton, 'Close');
    await tester.ensureVisible(close);
    await tester.pumpAndSettle();
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'plugin icon decodes at tile pixels and retains source aspect ratio',
    (tester) async {
      late Uint8List bytes;
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawColor(Colors.blue, ui.BlendMode.src);
        final picture = recorder.endRecording();
        final source = await picture.toImage(1024, 512);
        try {
          final data = (await source.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          bytes = data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
        } finally {
          source.dispose();
          picture.dispose();
        }
      });
      await _mount(
        tester,
        _SurfaceState(_SurfaceManager(icon: bytes)),
        AppTheme.light(),
        dpr: 2,
      );
      final image = tester.widget<Image>(find.byType(Image));
      final provider = image.image as ResizeImage;
      expect(provider.width, 112);
      expect(provider.height, 112);
      expect(provider.policy, ResizeImagePolicy.fit);
      final size = await tester.runAsync(() async {
        final decodedSize = Completer<Size>();
        final stream = provider.resolve(ImageConfiguration.empty);
        final listener = ImageStreamListener(
          (info, _) {
            if (!decodedSize.isCompleted) {
              decodedSize.complete(
                Size(info.image.width.toDouble(), info.image.height.toDouble()),
              );
            }
            info.dispose();
          },
          onError: (Object error, StackTrace? stack) =>
              decodedSize.completeError(error, stack),
        );
        stream.addListener(listener);
        try {
          return await decodedSize.future.timeout(const Duration(seconds: 5));
        } finally {
          stream.removeListener(listener);
        }
      });
      expect(size, const Size(112, 56));
      expect(tester.takeException(), isNull);
    },
  );
}
