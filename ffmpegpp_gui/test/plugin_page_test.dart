import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/plugins_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:ffmpegpp_gui/widgets/mobile_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _theme = <String, dynamic>{
  'kind': 'ffmpegpp.theme',
  'schema_version': 1,
  'id': 'smoke',
  'name': 'Smoke theme',
  'values': {'card_style': 'liquid'},
};
const _ai = <String, dynamic>{
  'kind': 'ffmpegpp.ai-config',
  'schema_version': 1,
  'bundle_id': 'example-ai',
  'name': 'Example models',
  'profiles': [
    {
      'source_id': 'example',
      'profile': {
        'name': 'Example provider',
        'provider': 'openai',
        'api_url': 'https://example.org/v1',
        'models': [
          {
            'id': 'example-model',
            'display_name': 'Example model',
            'capabilities': ['chat'],
          },
        ],
      },
    },
  ],
};

PluginManifest _manifest({
  bool preview = false,
  bool contributions = false,
  bool withNode = false,
  bool withSettings = false,
  String? wallpaper,
}) => PluginManifest.fromJson({
  'format_version': 1,
  'id': 'org.example.test',
  'api_version': 1,
  'app_version': '>=6.0.0-beta2 <7.0.0',
  'Basic_info': {
    'Name': 'Example plugin',
    'Version': '1.0.0',
    'IsPreview': preview,
    'Summary': 'Host integration test',
  },
  if (withNode) 'module': 'plugin.wasm',
  if (withNode)
    'Node_info': [
      {
        'id': 'volume',
        'name': 'Volume',
        'fun': 'Adjust audio volume',
        'IsLogic': true,
        'IO': {'inputs': 1, 'outputs': 1},
        'input_types': ['audio'],
        'output_type': 'audio',
        'schema_version': 1,
        'fields': [],
      },
    ],
  'permissions': {
    'files': {'read': true, 'write': true},
    'network': ['https://example.org'],
  },
  if (contributions)
    'themes': [
      {
        ..._theme,
        if (wallpaper != null) 'wallpaper': {'path': wallpaper},
      },
    ],
  if (withSettings)
    'settings': {
      'schema_version': 1,
      'fields': [
        {
          'key': 'gain',
          'label': 'Default gain',
          'localizations': {
            'en': {'label': 'Default gain'},
            'zh': {'label': '默认增益'},
          },
          'type': 'integer',
          'default': 2,
          'min': 0,
          'max': 10,
        },
      ],
    },
  if (contributions) 'ai_configs': [_ai],
});

final class _PickedPackage extends PlatformFile {
  final Uint8List bytes = Uint8List.fromList([1, 2, 3]);
  @override
  String get name => 'example.fppplugin';
  @override
  Uri get uri => Uri.parse('content://picker/example');
  @override
  Never get xFile => throw UnimplementedError();
  @override
  int? lengthSync() => bytes.length;
  @override
  Future<int?> length() async => bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

class _Picker extends FilePickerPlatform {
  final saved = Completer<Uint8List>();
  String? savedName;
  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => _PickedPackage();
  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    savedName = fileName;
    saved.complete(bytes);
    return Uri.parse('content://saved/sdk.zip');
  }
}

class _Manager extends PluginManager {
  _Manager(InstalledPlugin plugin)
    : records = [plugin],
      super(
        root: Directory.systemTemp,
        runtime: const UnavailablePluginRuntime(),
        appVersion: '6.0.0-beta2',
      );
  final List<InstalledPlugin> records;
  final calls = <String>[];
  Map<String, dynamic> preferences = {'gain': 2};
  Uint8List? wallpaperBytes;
  @override
  Map<String, dynamic> readSettings(String pluginId) =>
      Map.unmodifiable(preferences);
  @override
  Future<Map<String, dynamic>> updateSettings(
    String pluginId,
    Map<String, dynamic> values,
  ) async {
    records.single.manifest.settings!.validateValues(values);
    calls.add('settings:save');
    preferences = Map.of(values);
    return Map.unmodifiable(preferences);
  }

  @override
  Future<Map<String, dynamic>> resetSettings(String pluginId) async {
    calls.add('settings:reset');
    preferences = {'gain': 2};
    return Map.unmodifiable(preferences);
  }

  @override
  Future<Uint8List> readPackageAsset(
    String pluginId,
    String relativePath, {
    int maxBytes = 16 * 1024 * 1024,
  }) async => wallpaperBytes!;

  final nodeToggles = <String, bool>{};
  final inspected = Completer<void>();
  bool acknowledged = false;
  bool runtimeReady = true;
  Set<String> granted = {};
  @override
  bool get featureEnabled => runtimeReady;
  @override
  List<InstalledPlugin> get plugins => List.unmodifiable(records);
  @override
  InstalledPlugin? plugin(String id) =>
      records.where((record) => record.manifest.id == id).firstOrNull;
  @override
  Future<void> setEnabled(
    String id,
    bool enabled, {
    bool previewAcknowledged = false,
    Set<String> grantedPermissions = const {},
  }) async {
    calls.add('enabled:$enabled');
    acknowledged = previewAcknowledged;
    granted = grantedPermissions;
    final old = records.single;
    records[0] = InstalledPlugin(
      manifest: old.manifest,
      enabled: enabled,
      hasRollback: old.hasRollback,
      grantedPermissions: grantedPermissions,
    );
    notifyListeners();
  }

  @override
  Future<void> setNodeEnabled(
    String pluginId,
    String nodeId,
    bool enabled,
  ) async {
    nodeToggles[nodeId] = enabled;
    final old = records.single;
    final enabledNodeIds = Set<String>.of(old.enabledNodeIds);
    enabled ? enabledNodeIds.add(nodeId) : enabledNodeIds.remove(nodeId);
    records[0] = InstalledPlugin(
      manifest: old.manifest,
      enabled: old.enabled,
      grantedPermissions: old.grantedPermissions,
      enabledNodeIds: enabledNodeIds,
      hasRollback: old.hasRollback,
      lastError: old.lastError,
    );
    notifyListeners();
  }

  @override
  Future<void> uninstall(String id) async {
    calls.add('uninstall');
    records.clear();
    notifyListeners();
  }

  @override
  Future<void> rollback(String id) async {
    calls.add('rollback');
  }

  @override
  Future<void> selfCheck(String id) async {
    calls.add('selfcheck');
  }

  @override
  Future<PluginPackageInspection> inspectPackage(Uint8List bytes) async {
    calls.add('inspect');
    inspected.complete();
    return PluginPackageInspection(
      manifest: records.single.manifest,
      filePaths: ['manifest.json'],
      hasModule: false,
      compressedSize: bytes.length,
      expandedSize: 100,
    );
  }

  @override
  Future<InstalledPlugin> installPackage(Uint8List bytes) async {
    calls.add('install');
    return records.single;
  }
}

class _PageState extends AppState {
  _PageState(this.manager);
  PluginManager? manager;
  AppConfig fixture = AppConfig()
    ..language = 'en'
    ..pluginsEnabled = true
    ..cardStyle = 'gray'
    ..menuStyle = 'gray'
    ..pillStyle = 'gray';
  int updates = 0;
  @override
  AppConfig get config => fixture;
  @override
  PluginManager? get plugins => manager;
  @override
  Future<void> updateConfig(AppConfig Function(AppConfig) change) async {
    fixture = change(fixture);
    updates++;
    notifyListeners();
  }
}

Widget _host(_PageState state, {double scale = 1, ThemeData? theme}) =>
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: theme,
        themeMode: theme?.brightness == Brightness.dark
            ? ThemeMode.dark
            : ThemeMode.system,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: TextScaler.linear(scale),
          ),
          child: child!,
        ),
        home: const Scaffold(body: PluginsPage()),
      ),
    );

Future<void> _tapToolbarAction(WidgetTester tester, String label) async {
  final action = find.byWidgetPredicate(
    (widget) => widget is MobileGlassPillAction && widget.tooltip == label,
  );
  expect(action.hitTestable(), findsOneWidget);
  expect(tester.widget<MobileGlassPillAction>(action).onTap, isNotNull);
  await tester.tap(action);
}

Future<void> _menu(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('Plugin actions'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => debugIsMobilePlatformOverride = null);

  testWidgets('plugin counts are readable from the page title', (tester) async {
    final manager = _Manager(InstalledPlugin(manifest: _manifest()));
    final state = _PageState(manager);
    await tester.pumpWidget(_host(state));

    expect(find.byKey(const ValueKey('plugin_page_title')), findsOneWidget);
    expect(
      tester
          .widget<Semantics>(
            find.byKey(const ValueKey('plugin_stat_installed')),
          )
          .properties
          .label,
      'Installed: 1',
    );
    expect(
      tester
          .widget<Semantics>(find.byKey(const ValueKey('plugin_stat_enabled')))
          .properties
          .label,
      'Enabled: 0',
    );
    expect(find.text('Installed plugins'), findsNothing);
    expect(
      find.text(
        'Enable only plugins you trust, and manage each declared node individually.',
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    state.dispose();
    manager.dispose();
  });

  testWidgets('plugin introduction surface follows the dark theme', (
    tester,
  ) async {
    final manager = _Manager(InstalledPlugin(manifest: _manifest()));
    final state = _PageState(manager);
    final theme = ThemeData.dark(useMaterial3: true);
    await tester.pumpWidget(_host(state, theme: theme));

    final panel = tester.widget<Container>(
      find.byKey(const ValueKey('plugin_summary_panel')),
    );
    final color = (panel.decoration! as BoxDecoration).color;
    expect(color, theme.colorScheme.primary.withValues(alpha: 0.065));
    expect(color!.a, lessThan(1));
    expect(color, isNot(Colors.black));

    await tester.pumpWidget(const SizedBox());
    state.dispose();
    manager.dispose();
  });

  testWidgets('uninitialized manager shows a stable empty state', (
    tester,
  ) async {
    final state = _PageState(null);
    await tester.pumpWidget(_host(state));
    expect(find.text('Plugin manager is not initialized.'), findsOneWidget);
    final import = tester.widget<MobileGlassPillAction>(
      find.byWidgetPredicate(
        (widget) =>
            widget is MobileGlassPillAction &&
            widget.icon == Icons.file_download_outlined,
      ),
    );
    expect(import.onTap, isNull);
    final manager = _Manager(InstalledPlugin(manifest: _manifest()));
    state.manager = manager;
    await state.updateConfig((current) => current);
    await tester.pump();
    expect(find.text('Plugin manager is not initialized.'), findsNothing);
    expect(find.text('Example plugin'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    manager.dispose();
  });

  testWidgets(
    'settings-on state is distinct from a runtime that is not ready',
    (tester) async {
      final manager = _Manager(InstalledPlugin(manifest: _manifest()))
        ..runtimeReady = false;
      final state = _PageState(manager);
      await tester.pumpWidget(_host(state));
      expect(
        find.text('Plugin setting is on; runtime is not ready'),
        findsOneWidget,
      );
      expect(
        find.text(
          'To use plugins, go to Settings → Experimental features and turn on “Enable plugins”.',
        ),
        findsNothing,
      );
      final enable = tester.widget<FilledButton>(
        find.byKey(const ValueKey('plugin_toggle_org.example.test')),
      );
      expect(enable.onPressed, isNull);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      manager.dispose();
    },
  );

  testWidgets(
    'declared nodes can be toggled individually from the plugin card',
    (tester) async {
      final manager = _Manager(
        InstalledPlugin(manifest: _manifest(withNode: true)),
      );
      final state = _PageState(manager);
      await tester.pumpWidget(_host(state));
      await tester.tap(find.text('Declared nodes'));
      await tester.pumpAndSettle();

      final nodeSwitch = find.byType(Switch).first;
      await tester.ensureVisible(nodeSwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(nodeSwitch).value, isTrue);
      await tester.tap(nodeSwitch);
      await tester.pumpAndSettle();
      expect(manager.nodeToggles['volume'], isFalse);
      expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);

      await tester.pumpWidget(const SizedBox());
      state.dispose();
      manager.dispose();
    },
  );

  testWidgets('declared-node cards follow the configured AppCard style', (
    tester,
  ) async {
    final manager = _Manager(
      InstalledPlugin(manifest: _manifest(withNode: true)),
    );
    final state = _PageState(manager)..fixture.cardStyle = 'theme';
    await tester.pumpWidget(_host(state));
    await tester.tap(find.text('Configure nodes'));
    await tester.pumpAndSettle();

    final nodeCard = tester.widget<AppCard>(
      find.byKey(const ValueKey('plugin_node_card_org.example.test_volume')),
    );
    expect(nodeCard.style, 'theme');
    expect(nodeCard.radius, 14);
    expect(nodeCard.margin, const EdgeInsets.only(top: 8));

    await tester.pumpWidget(const SizedBox());
    state.dispose();
    manager.dispose();
  });

  for (final action in ['Configure nodes', 'View details']) {
    testWidgets(
      '$action keeps node switches live while the dialog stays open',
      (tester) async {
        final manager = _Manager(
          InstalledPlugin(manifest: _manifest(withNode: true)),
        );
        final state = _PageState(manager);
        await tester.pumpWidget(_host(state));
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();

        final nodeSwitch = find.byType(Switch).last;
        await tester.ensureVisible(nodeSwitch);
        expect(tester.widget<Switch>(nodeSwitch).value, isTrue);
        await tester.tap(nodeSwitch);
        await tester.pumpAndSettle();
        expect(manager.nodeToggles['volume'], isFalse);
        expect(tester.widget<Switch>(nodeSwitch).value, isFalse);
        expect(tester.widget<Switch>(nodeSwitch).onChanged, isNotNull);

        await tester.tap(nodeSwitch);
        await tester.pumpAndSettle();
        expect(manager.nodeToggles['volume'], isTrue);
        expect(tester.widget<Switch>(nodeSwitch).value, isTrue);

        await manager.setNodeEnabled('org.example.test', 'volume', false);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(nodeSwitch).value, isFalse);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(find.byType(Switch).last).value, isFalse);
        expect(manager.calls, isEmpty);

        await tester.pumpWidget(const SizedBox());
        state.dispose();
        manager.dispose();
      },
    );
  }

  testWidgets(
    'preview acknowledgement gates enable and permissions start denied',
    (tester) async {
      final manager = _Manager(
        InstalledPlugin(manifest: _manifest(preview: true)),
      );
      final state = _PageState(manager);
      await tester.pumpWidget(_host(state));
      await tester.tap(
        find.byKey(const ValueKey('plugin_toggle_org.example.test')),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('does not security-test or audit plugin code'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'Developers are not responsible for consequences of misuse',
        ),
        findsOneWidget,
      );
      final enable = find.widgetWithText(FilledButton, 'Confirm and enable');
      expect(tester.widget<FilledButton>(enable).onPressed, isNull);
      expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .every((tile) => tile.value == false),
        isTrue,
      );
      await tester.tap(
        find.text('I have reviewed the source and want to enable this plugin'),
      );
      await tester.tap(find.text('I understand this preview may be unstable'));
      final readPermission = find.text('Read private plugin data');
      await tester.ensureVisible(readPermission);
      await tester.pump();
      await tester.tap(readPermission);
      await tester.pump();
      expect(tester.widget<FilledButton>(enable).onPressed, isNotNull);
      await tester.ensureVisible(find.text('Confirm and enable'));
      await tester.pump();
      await tester.tap(enable);
      await tester.pumpAndSettle();
      expect(manager.acknowledged, isTrue);
      expect(manager.granted, {'files.read'});
      expect(manager.calls, ['enabled:true']);
      await tester.tap(
        find.byKey(const ValueKey('plugin_toggle_org.example.test')),
      );
      await tester.pumpAndSettle();
      expect(manager.calls.last, 'enabled:false');
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      manager.dispose();
    },
  );

  testWidgets('cancelled enabling never changes plugin state', (tester) async {
    final manager = _Manager(InstalledPlugin(manifest: _manifest()));
    final state = _PageState(manager);
    await tester.pumpWidget(_host(state));
    await tester.tap(
      find.byKey(const ValueKey('plugin_toggle_org.example.test')),
    );
    await tester.pumpAndSettle();
    final cancel = find.text('Cancel');
    await tester.ensureVisible(cancel);
    await tester.pump();
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(manager.calls, isEmpty);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    manager.dispose();
  });

  testWidgets(
    'metadata selfcheck and rollback route only to manager after confirmation',
    (tester) async {
      final manager = _Manager(
        InstalledPlugin(manifest: _manifest(), hasRollback: true),
      );
      final state = _PageState(manager);
      await tester.pumpWidget(_host(state));
      await _menu(tester, 'Verify metadata');
      expect(manager.calls, ['selfcheck']);
      await _menu(tester, 'Roll back');
      expect(manager.calls, ['selfcheck']);
      await tester.tap(find.widgetWithText(FilledButton, 'Roll back'));
      await tester.pumpAndSettle();
      expect(manager.calls, ['selfcheck', 'rollback']);
      await _menu(tester, 'Uninstall');
      expect(manager.calls, ['selfcheck', 'rollback']);
      await tester.tap(find.widgetWithText(FilledButton, 'Uninstall'));
      await tester.pumpAndSettle();
      expect(manager.calls.last, 'uninstall');
      expect(find.text('No plugins installed'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      manager.dispose();
    },
  );

  testWidgets(
    'disabled plugin settings validate drafts, save and confirm reset',
    (tester) async {
      final manager = _Manager(
        InstalledPlugin(
          manifest: _manifest(withSettings: true),
          enabled: false,
        ),
      );
      final state = _PageState(manager);
      await tester.pumpWidget(_host(state));
      await tester.tap(
        find.byKey(const ValueKey('plugin_settings_org.example.test')),
      );
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('plugin_field_gain'));
      await tester.enterText(field, '99');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('plugin_settings_save')),
            )
            .onPressed,
        isNull,
      );
      expect(manager.preferences['gain'], 2);
      await tester.enterText(field, '7');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin_settings_save')));
      await tester.pumpAndSettle();
      expect(manager.preferences['gain'], 7);
      expect(manager.calls, ['settings:save']);
      expect(state.updates, 0);
      await tester.tap(
        find.byKey(const ValueKey('plugin_settings_org.example.test')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin_settings_reset')));
      await tester.pumpAndSettle();
      expect(manager.calls, ['settings:save']);
      await tester.tap(find.widgetWithText(FilledButton, 'Reset'));
      await tester.pumpAndSettle();
      expect(manager.preferences['gain'], 2);
      expect(manager.calls, ['settings:save', 'settings:reset']);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      manager.dispose();
    },
  );

  testWidgets('cancelling plugin settings never persists a draft', (
    tester,
  ) async {
    final manager = _Manager(
      InstalledPlugin(manifest: _manifest(withSettings: true)),
    );
    final state = _PageState(manager);
    await tester.pumpWidget(_host(state));
    await tester.tap(
      find.byKey(const ValueKey('plugin_settings_org.example.test')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('plugin_field_gain')),
      '6',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(manager.preferences['gain'], 2);
    expect(manager.calls, isEmpty);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    manager.dispose();
  });

  testWidgets('theme confirmation does not overwrite a later user setting', (
    tester,
  ) async {
    final manager = _Manager(
      InstalledPlugin(manifest: _manifest(contributions: true), enabled: true),
    );
    final state = _PageState(manager);
    await tester.pumpWidget(_host(state));
    await tester.tap(find.text('Smoke theme'));
    await tester.pumpAndSettle();
    state.fixture.cardStyle = 'blur';
    await tester.tap(find.widgetWithText(FilledButton, 'Apply theme settings'));
    await tester.pumpAndSettle();
    expect(state.config.cardStyle, 'blur');
    expect(state.updates, 0);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    manager.dispose();
  });

  testWidgets(
    'wallpaper preview decodes safely and cancellation keeps config',
    (tester) async {
      final manager = _Manager(
        InstalledPlugin(
          manifest: _manifest(
            contributions: true,
            wallpaper: 'assets/still.png',
          ),
          enabled: true,
        ),
      );
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(const Color(0xff123456), ui.BlendMode.src);
      final picture = recorder.endRecording();
      await tester.runAsync(() async {
        final image = await picture.toImage(2, 2);
        try {
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          manager.wallpaperBytes = data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
        } finally {
          image.dispose();
          picture.dispose();
        }
      });
      final state = _PageState(manager)
        ..fixture.backgroundImage = '/user/current.png';
      await tester.pumpWidget(_host(state));
      await tester.tap(find.text('Smoke theme'));
      final preview = find.text('Preview theme import');
      final waiting = Stopwatch()..start();
      // The real decoder can finish between frames; a fixed sleep can race it.
      while (preview.evaluate().isEmpty &&
          waiting.elapsed < const Duration(seconds: 10)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(preview, findsOneWidget);
      expect(find.byType(Image), findsWidgets);
      expect(state.config.backgroundImage, '/user/current.png');
      expect(state.updates, 0);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.config.backgroundImage, '/user/current.png');
      expect(state.updates, 0);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      manager.dispose();
    },
  );

  testWidgets('theme contribution is previewed then applied via updateConfig', (
    tester,
  ) async {
    final manager = _Manager(
      InstalledPlugin(manifest: _manifest(contributions: true), enabled: true),
    );
    final state = _PageState(manager);
    await tester.pumpWidget(_host(state));
    await tester.tap(find.text('Smoke theme'));
    await tester.pumpAndSettle();
    expect(find.text('Preview theme import'), findsOneWidget);
    expect(state.config.cardStyle, 'gray');
    expect(state.updates, 0);
    await tester.tap(find.widgetWithText(FilledButton, 'Apply theme settings'));
    await tester.pumpAndSettle();
    expect(state.config.cardStyle, 'liquid');
    expect(state.updates, 1);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    manager.dispose();
  });

  testWidgets(
    'AI import previews suppliers and adds disabled credential-free profiles',
    (tester) async {
      final manager = _Manager(
        InstalledPlugin(
          manifest: _manifest(contributions: true),
          enabled: true,
        ),
      );
      final state = _PageState(manager);
      await tester.pumpWidget(_host(state));
      await tester.tap(find.text('Example models'));
      await tester.pumpAndSettle();
      expect(find.text('Preview AI configuration import'), findsOneWidget);
      expect(find.text('https://example.org/v1'), findsOneWidget);
      expect(state.config.aiProfiles, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Import'));
      await tester.pumpAndSettle();
      expect(state.config.aiProfiles, hasLength(1));
      expect(state.config.aiProfiles.single.enabled, isFalse);
      expect(state.config.aiProfiles.single.apiKey, isEmpty);
      expect(state.config.aiProfiles.single.models.single.id, 'example-model');
      expect(state.config.activeAiProfileId, isEmpty);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      manager.dispose();
    },
  );

  testWidgets('package is inspected before an explicit disabled installation', (
    tester,
  ) async {
    final manager = _Manager(InstalledPlugin(manifest: _manifest()));
    final state = _PageState(manager);
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _Picker();
    addTearDown(() => FilePickerPlatform.instance = previous);
    await tester.pumpWidget(_host(state));
    await _tapToolbarAction(tester, 'Import plugin');
    await tester.pumpAndSettle();
    expect(manager.calls, ['inspect']);
    expect(find.text('Install plugin preview'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Install disabled'));
    await tester.pumpAndSettle();
    expect(manager.calls, ['inspect', 'install']);
    expect(manager.plugins.single.enabled, isFalse);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    manager.dispose();
  });

  testWidgets('SDK export saves real archive bytes through the file picker', (
    tester,
  ) async {
    final state = _PageState(null);
    final picker = _Picker();
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    await tester.pumpWidget(_host(state));
    await _tapToolbarAction(tester, 'New plugin · Export SDK');
    await tester.pumpAndSettle();
    expect(picker.saved.isCompleted, isTrue);
    await tester.pumpAndSettle();
    final archive = ZipDecoder().decodeBytes(await picker.saved.future);
    expect(picker.savedName, 'ffmpegpp-plugin-sdk-v1.zip');
    expect(archive.findFile('include/ffmpegpp_plugin.h'), isNotNull);
    expect(archive.findFile('examples/audio-gain/plugin.c'), isNotNull);
    expect(archive.findFile('tools/build_plugin.py'), isNotNull);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  testWidgets('AI merge targets are explicit and preserve local credentials', (
    tester,
  ) async {
    final manager = _Manager(
      InstalledPlugin(manifest: _manifest(contributions: true), enabled: true),
    );
    final state = _PageState(manager);
    state.fixture.aiProfiles.add(
      AiProfile(
        id: 'local',
        name: 'Local provider',
        provider: 'openai',
        apiUrl: 'https://example.org/v1',
        apiKey: 'keep-secret',
        models: [AiModelEntry(id: 'local-model')],
      ),
    );
    state.fixture.activeAiProfileId = 'local';
    await tester.pumpWidget(_host(state));
    await tester.tap(find.text('Example models'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ai_target_example')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Merge into Local provider').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Import'));
    await tester.pumpAndSettle();
    expect(state.config.aiProfiles, hasLength(1));
    expect(state.config.aiProfiles.single.apiKey, 'keep-secret');
    expect(state.config.aiProfiles.single.models.map((model) => model.id), [
      'local-model',
      'example-model',
    ]);
    expect(state.config.activeAiProfileId, 'local');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    manager.dispose();
  });

  testWidgets('contribution confirmation rechecks current plugin state', (
    tester,
  ) async {
    final manager = _Manager(
      InstalledPlugin(manifest: _manifest(contributions: true), enabled: true),
    );
    final state = _PageState(manager);
    await tester.pumpWidget(_host(state));
    await tester.tap(find.text('Smoke theme'));
    await tester.pumpAndSettle();
    await manager.setEnabled('org.example.test', false);
    await tester.tap(find.widgetWithText(FilledButton, 'Apply theme settings'));
    await tester.pumpAndSettle();
    expect(state.updates, 0);
    expect(state.config.cardStyle, 'gray');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    manager.dispose();
  });

  testWidgets('mobile compact page remains usable at large text scale', (
    tester,
  ) async {
    debugIsMobilePlatformOverride = true;
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final manager = _Manager(
      InstalledPlugin(manifest: _manifest(contributions: true)),
    );
    final state = _PageState(manager);
    await tester.pumpWidget(_host(state, scale: 1.6));
    expect(find.byType(MobilePillTopBar), findsOneWidget);
    expect(
      find.byKey(const ValueKey('plugin_toggle_org.example.test')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    manager.dispose();
  });
}
