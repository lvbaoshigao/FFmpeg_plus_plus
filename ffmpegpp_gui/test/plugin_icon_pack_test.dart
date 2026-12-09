import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_icon_pack.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/app_icon.dart';
import 'package:ffmpegpp_gui/widgets/icon_pack_settings.dart';
import 'package:ffmpegpp_gui/widgets/tabler_icon.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Map<String, dynamic> _json({
  Map<String, String>? icons,
  Object name = 'Test icons',
}) => {
  'kind': 'ffmpegpp.icon-pack',
  'schema_version': 1,
  'id': 'test-pack',
  'name': name,
  'icons': icons ?? {'settings': 'icons/settings.png'},
};

PluginIconPackSource _source({Map<String, String>? icons}) =>
    PluginIconPackSource(
      pluginId: 'org.test.icons',
      pack: PluginIconPack.fromJson(_json(icons: icons)),
    );

Future<Uint8List> _png() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    const ui.Rect.fromLTWH(0, 0, 2, 2),
    ui.Paint()..color = const ui.Color(0xffffffff),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(2, 2);
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

// A valid ancillary PNG chunk makes byte-budget tests independent of compression.
Uint8List _padPng(Uint8List source, int targetLength) {
  final padding = targetLength - source.length - 12;
  final chunk = Uint8List(padding + 12);
  ByteData.sublistView(chunk).setUint32(0, padding);
  chunk.setRange(4, 8, 'npAD'.codeUnits);
  var crc = 0xffffffff;
  for (final byte in chunk.sublist(4, chunk.length - 4)) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  ByteData.sublistView(chunk).setUint32(chunk.length - 4, crc ^ 0xffffffff);
  return Uint8List.fromList([
    ...source.sublist(0, source.length - 12),
    ...chunk,
    ...source.sublist(source.length - 12),
  ]);
}

class _Manager implements PluginManager {
  _Manager(this.plugins, this.activeIds);
  @override
  final List<InstalledPlugin> plugins;
  final Set<String> activeIds;
  @override
  bool isActive(String id, {int? generation}) => activeIds.contains(id);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _State extends AppState {
  _State(this.plugins);
  @override
  final PluginManager? plugins;
  @override
  final AppConfig config = AppConfig(language: 'en');
  @override
  Future<void> updateConfig(AppConfig Function(AppConfig) transform) async {
    transform(config);
    notifyListeners();
  }
}

InstalledPlugin _plugin(String id, {String name = 'Test extension'}) =>
    InstalledPlugin(
      manifest: PluginManifest(
        id: id,
        appVersion: '>=1.0.0',
        basicInfo: PluginBasicInfo(
          name: name,
          version: '1.0.0',
          isPreview: false,
          summary: '',
        ),
        iconPacks: [_json(name: name)],
      ),
      enabled: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Uint8List png;
  setUpAll(() async {
    png = await _png();
  });

  test('settings appearance symbols use shared Tabler artwork', () {
    expect(appGlyphFor(Icons.brightness_6_outlined), TablerGlyph.brightness);
    expect(appGlyphFor(Icons.wallpaper_outlined), TablerGlyph.photo);
    expect(appGlyphFor(Icons.text_fields), TablerGlyph.lineHeight);
    expect(appGlyphFor(Icons.translate), TablerGlyph.language);
    expect(appGlyphFor(Icons.language_outlined), TablerGlyph.language);
    expect(
      TablerGlyph.language.assetName,
      'assets/tabler_icons/outline/language.svg',
    );
  });

  test('icon identifiers and locale tags reject line-break suffixes', () {
    for (final suffix in ['\n', '\r\n']) {
      expect(
        () => PluginIconPack.fromJson({..._json(), 'id': 'test-pack$suffix'}),
        throwsFormatException,
      );
      expect(
        () =>
            PluginIconPack.fromJson(_json(icons: {'settings$suffix': 'a.png'})),
        throwsFormatException,
      );
      expect(
        () => PluginIconPack.fromJson(
          _json(name: {'en$suffix': 'Invalid locale'}),
        ),
        throwsFormatException,
      );
    }
    expect(
      () => PluginIconPack.fromJson({..._json(), 'schema_version': 1.0}),
      throwsFormatException,
    );
  });

  test(
    'icon declarations use stable glyph keys and localized parent fallback',
    () {
      final pack = PluginIconPack.fromJson(
        _json(
          icons: {
            'device-floppy': 'icons/save.PNG',
            'player-play': 'icons/play.webp',
          },
          name: {'en': 'Icons', 'zh': '图标', 'zh_Hant': '圖示', 'ja': 'アイコン'},
        ),
      );
      expect(pack.icons.keys, ['device-floppy', 'player-play']);
      expect(pack.displayName('ZH-hant-TW'), '圖示');
      expect(pack.displayName('zh-CN'), '图标');
      expect(pack.displayName('ja-JP'), 'アイコン');
      expect(pack.displayName('fr'), 'Icons');
      expect(pack.displayName('invalid locale'), 'Icons');
      expect(PluginIconPack.fromJson(pack.toJson()).toJson(), pack.toJson());
      expect(TablerGlyph.deviceFloppy.key, 'device-floppy');
      expect(TablerGlyph.playerPlay.key, 'player-play');
      expect(
        () => pack.icons['settings'] = 'unsafe.png',
        throwsUnsupportedError,
      );
    },
  );

  test('unsafe paths, formats, oversized catalogs and malformed names are rejected', () {
    for (final path in [
      '/tmp/icon.png',
      '../icon.png',
      'icons/../icon.png',
      'icons/./icon.png',
      'icons//icon.png',
      r'icons\icon.png',
      'C:/icon.png',
      'https://host/icon.png',
      'icons/%2e%2e/icon.png',
      'icons/icon.png?q=1',
      'icons/icon.png#fragment',
      'icons/white space.png',
      'icons/icon.svg',
      'icons/icon.gif',
      'iconpng',
    ]) {
      expect(
        () => PluginIconPack.fromJson(_json(icons: {'settings': path})),
        throwsFormatException,
        reason: path,
      );
    }
    expect(
      () => PluginIconPack.fromJson(_json(icons: {})),
      throwsFormatException,
    );
    expect(
      () => PluginIconPack.fromJson(
        _json(
          icons: {
            for (var index = 0; index < 129; index++)
              'icon-$index': 'icons/a.png',
          },
        ),
      ),
      throwsFormatException,
    );
    for (final key in [
      'deviceFloppy',
      'icons/settings',
      'settings.svg',
      'bad_key',
    ]) {
      expect(
        () => PluginIconPack.fromJson(_json(icons: {key: 'icons/a.png'})),
        throwsFormatException,
      );
    }
    expect(
      () => PluginIconPack.fromJson({..._json(), 'schema_version': 1.0}),
      throwsFormatException,
    );
    expect(
      () => PluginIconPack.fromJson({..._json(), 'unexpected': true}),
      throwsFormatException,
    );
    expect(
      () => PluginIconPack.fromJson(
        _json(name: {'zh-Hant': '一', 'ZH_hant': '二'}),
      ),
      throwsFormatException,
    );
    expect(
      () => PluginIconPack.fromJson(_json(name: {'en': 'x' * 121})),
      throwsFormatException,
    );
  });

  test(
    'bitmap validation enforces magic, dimensions, truncation and byte budgets',
    () {
      expect(
        () => validatePluginIconPackBytes(png, path: 'icons/a.png'),
        returnsNormally,
      );
      expect(
        () => validatePluginIconPackBytes(png, path: 'icons/a.jpg'),
        throwsFormatException,
      );
      expect(
        () => validatePluginIconPackBytes(
          png.sublist(0, 30),
          path: 'icons/a.png',
        ),
        throwsFormatException,
      );
      final tooWide = Uint8List.fromList(png);
      ByteData.sublistView(tooWide).setUint32(16, 1025);
      expect(
        () => validatePluginIconPackBytes(tooWide, path: 'icons/a.png'),
        throwsFormatException,
      );
      expect(
        () => validatePluginIconPackBytes(
          Uint8List(pluginIconMaxBytes + 1),
          path: 'a.png',
        ),
        throwsFormatException,
      );
      final maximum = _padPng(png, pluginIconMaxBytes);
      expect(
        () => validatePluginIconPackBytes(maximum, path: 'a.png'),
        returnsNormally,
      );
      final eight = PluginIconPack.fromJson(
        _json(
          icons: {
            for (var index = 0; index < 8; index++)
              'icon-$index': 'icons/a.png',
          },
        ),
      );
      expect(
        () => validatePluginIconPackAssets(eight, {'icons/a.png': maximum}),
        returnsNormally,
      );
      final nine = PluginIconPack.fromJson(
        _json(
          icons: {
            for (var index = 0; index < 9; index++)
              'icon-$index': 'icons/a.png',
          },
        ),
      );
      expect(
        () => validatePluginIconPackAssets(nine, {'icons/a.png': maximum}),
        throwsFormatException,
      );
      expect(
        () => validatePluginIconPackAssets(eight, {}),
        throwsFormatException,
      );
    },
  );

  test(
    'PNG, JPEG and WebP images decode into the same bounded snapshot',
    () async {
      final assets = <String, Uint8List>{
        'icons/a.png': png,
        'icons/a.jpg': base64Decode(
          '/9j/4AAQSkZJRgABAgAAAQABAAD//gAQTGF2YzYxLjE5LjEwMQD/2wBDAAgEBAQEBAUFBQUFBQYGBgYGBgYGBgYGBgYHBwcICAgHBwcGBgcHCAgICAkJCQgICAgJCQoKCgwMCwsODg4RERT/xABLAAEBAAAAAAAAAAAAAAAAAAAABwEBAAAAAAAAAAAAAAAAAAAAABABAAAAAAAAAAAAAAAAAAAAABEBAAAAAAAAAAAAAAAAAAAAAP/AABEIAAIAAgMBIgACEQADEQD/2gAMAwEAAhEDEQA/AL+AD//Z',
        ),
        'icons/a.webp': base64Decode(
          'UklGRiQAAABXRUJQVlA4IBgAAAAwAQCdASoCAAIAAgA0JaQAA3AA/vuUAAA=',
        ),
      };
      final source = _source(
        icons: {
          'settings': 'icons/a.png',
          'device-floppy': 'icons/a.jpg',
          'player-play': 'icons/a.webp',
        },
      );
      validatePluginIconPackAssets(source.pack, assets);
      final registry = PluginIconRegistry();
      addTearDown(registry.dispose);
      await registry.refresh(
        selectedId: source.id,
        activePacks: [source],
        loadAsset: (_, path, {required maxBytes}) async => assets[path]!,
      );
      expect(registry.selectedId, source.id);
      for (final entry in source.pack.icons.entries) {
        expect(registry.bytesFor(entry.key), assets[entry.value]);
      }
    },
  );

  test('registry publishes immutable owned bytes and clears immediately on disable', () async {
    final registry = PluginIconRegistry();
    addTearDown(registry.dispose);
    final source = _source();
    final mutable = Uint8List.fromList(png);
    await registry.refresh(
      selectedId: source.id,
      activePacks: [source],
      loadAsset: (pluginId, path, {required maxBytes}) async {
        expect(pluginId, 'org.test.icons');
        expect(path, 'icons/settings.png');
        expect(maxBytes, pluginIconMaxBytes);
        return mutable;
      },
    );
    expect(registry.selectedId, source.id);
    final bytes = registry.bytesFor('settings')!;
    expect(bytes, png);
    mutable[0] = 0;
    expect(bytes[0], 137);
    expect(() => bytes[0] = 0, throwsUnsupportedError);
    expect(registry.bytesFor('player-play'), isNull);
    expect(registry.bytesForPack('other/pack', 'settings'), isNull);
    final refresh = registry.refresh(
      selectedId: source.id,
      activePacks: [],
      loadAsset: (_, _, {required maxBytes}) async =>
          throw StateError('must not load'),
    );
    expect(registry.selectedId, '');
    expect(registry.bytesFor('settings'), isNull);
    expect(registry.catalog, isEmpty);
    await refresh;
  });

  test(
    'late reads cannot revive a disabled pack or replace a newer selection',
    () async {
      final registry = PluginIconRegistry();
      addTearDown(registry.dispose);
      final source = _source();
      final pending = Completer<Uint8List>();
      final old = registry.refresh(
        selectedId: source.id,
        activePacks: [source],
        loadAsset: (_, _, {required maxBytes}) => pending.future,
      );
      await registry.refresh(
        selectedId: '',
        activePacks: [],
        loadAsset: (_, _, {required maxBytes}) async => png,
      );
      pending.complete(png);
      await old;
      expect(registry.selectedId, '');
      expect(registry.bytesFor('settings'), isNull);
      expect(registry.loading, isFalse);
    },
  );

  test('missing, oversized and undecodable selected packs safely use builtins', () async {
    final registry = PluginIconRegistry();
    addTearDown(registry.dispose);
    final source = _source();
    for (final loader in <PluginIconAssetLoader>[
      (_, _, {required maxBytes}) async => throw StateError('removed'),
      (_, _, {required maxBytes}) async => Uint8List(pluginIconMaxBytes + 1),
      (_, _, {required maxBytes}) async => Uint8List.fromList([1, 2, 3]),
    ]) {
      await registry.refresh(
        selectedId: source.id,
        activePacks: [source],
        loadAsset: loader,
      );
      expect(registry.selectedId, '');
      expect(registry.failedId, source.id);
      expect(registry.bytesFor('settings'), isNull);
      expect(registry.loading, isFalse);
    }
    // Valid dimensions/header do not suffice: corrupted pixel data must decode.
    final corrupt = Uint8List.fromList(png);
    var chunk = 8;
    final data = ByteData.sublistView(corrupt);
    while (String.fromCharCodes(corrupt.sublist(chunk + 4, chunk + 8)) !=
        'IDAT') {
      chunk += data.getUint32(chunk) + 12;
    }
    corrupt.fillRange(chunk + 8, chunk + 8 + data.getUint32(chunk), 0);
    await registry.refresh(
      selectedId: source.id,
      activePacks: [source],
      loadAsset: (_, _, {required maxBytes}) async => corrupt,
    );
    expect(registry.selectedId, '');
    expect(registry.bytesFor('settings'), isNull);
  });

  testWidgets(
    'language settings load dedicated bundled artwork and keep labels',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(
            child: Column(
              children: [
                AppIcon(Icons.translate, semanticLabel: 'Translation'),
                AppIcon(Icons.language_outlined, semanticLabel: 'Language'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SvgPicture), findsNWidgets(2));
      expect(
        tester
            .widgetList<TablerIcon>(find.byType(TablerIcon))
            .every((icon) => icon.glyph == TablerGlyph.language),
        isTrue,
      );
      expect(find.bySemanticsLabel('Translation'), findsOneWidget);
      expect(find.bySemanticsLabel('Language'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'custom AppIcon keeps semantics, size, tint and RTL then falls back',
    (tester) async {
      final registry = PluginIconRegistry.instance;
      final source = _source(icons: {'arrow-left': 'icons/back.png'});
      await tester.runAsync(
        () => registry.refresh(
          selectedId: source.id,
          activePacks: [source],
          loadAsset: (_, _, {required maxBytes}) async => png,
        ),
      );
      addTearDown(
        () => registry.refresh(
          selectedId: '',
          activePacks: [],
          loadAsset: (_, _, {required maxBytes}) async => png,
        ),
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: IconTheme(
              data: IconThemeData(
                size: 20,
                color: Color(0xCC123456),
                opacity: 0.5,
              ),
              child: Center(
                child: AppIcon(Icons.arrow_back, semanticLabel: 'Go back'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      final image = tester.widget<Image>(find.byType(Image));
      expect(image.width, 20);
      expect(image.height, 20);
      expect(image.color, const Color(0xCC123456).withValues(alpha: 0.4));
      expect(image.colorBlendMode, BlendMode.srcIn);
      expect(find.bySemanticsLabel('Go back'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppIcon),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Transform && widget.transform.storage[0] == -1,
          ),
        ),
        findsOneWidget,
      );
      await registry.refresh(
        selectedId: source.id,
        activePacks: [],
        loadAsset: (_, _, {required maxBytes}) async => png,
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(find.byType(SvgPicture), findsOneWidget);
      expect(find.bySemanticsLabel('Go back'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Tabler icons scale with text and unknown material icons retain builtin rendering',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(2)),
            child: IconTheme(
              data: IconThemeData(size: 18, color: Colors.blue),
              child: Column(
                children: [
                  TablerIcon(
                    TablerGlyph.settings,
                    applyTextScaling: true,
                    semanticLabel: 'Settings',
                  ),
                  AppIcon(
                    Icons.accessibility_new,
                    semanticLabel: 'Accessibility',
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(TablerIcon)), const Size(36, 36));
      expect(find.bySemanticsLabel('Settings'), findsOneWidget);
      expect(find.bySemanticsLabel('Accessibility'), findsOneWidget);
      expect(find.byType(SvgPicture), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'settings lists active packs, persists selection and adapts to large RTL text',
    (tester) async {
      final active = _plugin('org.test.active', name: '图标扩展 ${'长名称' * 30}');
      final disabled = _plugin('org.test.disabled', name: 'Disabled icons');
      final manager = _Manager([active, disabled], {active.manifest.id});
      final state = _State(manager);
      addTearDown(state.dispose);
      var managementOpened = false;
      tester.view
        ..physicalSize = const Size(320, 720)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: IconPackSettings(
                    onManagePlugins: () => managementOpened = true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Built-in icons'), findsOneWidget);
      expect(find.text('Disabled icons'), findsNothing);
      final choice = find.byKey(
        const ValueKey('icon-pack-choice:org.test.active/test-pack'),
      );
      await tester.ensureVisible(choice);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(state.config.iconPackId, 'org.test.active/test-pack');
      final builtin = find.byKey(const ValueKey('icon-pack-choice:'));
      await tester.ensureVisible(builtin);
      await tester.tap(builtin);
      await tester.pumpAndSettle();
      expect(state.config.iconPackId, '');
      final management = find.text('Manage plugins / import extensions');
      await tester.ensureVisible(management);
      await tester.tap(management);
      expect(managementOpened, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
