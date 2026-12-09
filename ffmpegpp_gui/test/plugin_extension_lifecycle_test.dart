import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_node_catalog.dart';
import 'package:ffmpegpp_gui/plugins/plugin_storage.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> manifest({
  String id = 'org.example.language',
  bool wasm = false,
}) => {
  'format_version': 1,
  'api_version': 1,
  'app_version': '*',
  'id': id,
  'Basic_info': {
    'Name': 'Language',
    'Version': '1.0.0',
    'IsPreview': false,
    'Summary': 'Example',
  },
  if (wasm) 'module': 'plugin.wasm',
  'languages': ['ja'],
  'required_capabilities': ['language_packs.v1', 'plugin_languages.v1'],
  'language_packs': [
    {
      'kind': 'ffmpegpp.language',
      'schema_version': 1,
      'locale': 'ja',
      'name': '日本語',
      'strings': {'settingsTitle': '設定'},
    },
  ],
};
Uint8List package(Map<String, dynamic> value) {
  final bytes = utf8.encode(jsonEncode(value));
  final archive = Archive()
    ..addFile(ArchiveFile('manifest.json', bytes.length, bytes));
  if (value.containsKey('module')) {
    archive.addFile(
      ArchiveFile('plugin.wasm', 8, [0, 97, 115, 109, 1, 0, 0, 0]),
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

class MemoryStorage extends PluginStorage {
  MemoryStorage(this.records) : super(Directory.systemTemp);
  List<PluginStoredRecord> records;
  @override
  Future<void> initialize() async {}
  @override
  Future<List<PluginStoredRecord>> load() async => records;
  @override
  Future<void> validateVersion(PluginStoredVersion version) async {}
  @override
  Future<void> save(Iterable<PluginStoredRecord> records) async {
    this.records = records.toList();
  }
}

void main() {
  test(
    'language-only packages install, enable and disable without invoking WASM',
    () async {
      final root = await Directory.systemTemp.createTemp('fpp-language-test-');
      addTearDown(() => root.delete(recursive: true));
      var calls = 0;
      final manager = PluginManager(
        root: root,
        appVersion: '6.0.0-beta3',
        catalog: PluginNodeCatalog(),
        runtime: CallbackPluginRuntime((module, entry, request, limits) async {
          calls++;
          throw StateError('No native runtime');
        }),
      );
      addTearDown(manager.dispose);
      await manager.initialize();
      await manager.setFeatureEnabled(true, runtimeAvailable: false);
      final installed = await manager.installPackage(package(manifest()));
      expect(installed.enabled, isFalse);
      await manager.setEnabled(installed.manifest.id, true);
      expect(manager.isActive(installed.manifest.id), isTrue);
      expect(
        manager.plugins.single.manifest.languagePacks.single['locale'],
        'ja',
      );
      expect(calls, 0);
      await manager.setEnabled(installed.manifest.id, false);
      expect(manager.isActive(installed.manifest.id), isFalse);
      await manager.uninstall(installed.manifest.id);
      expect(manager.plugins, isEmpty);
    },
  );

  test('offline startup preserves enabled WASM selection and validates data-only packages', () async {
    final declarations = [
      manifest(),
      manifest(id: 'org.example.wasm', wasm: true),
    ];
    final storage = MemoryStorage([
      for (var index = 0; index < declarations.length; index++)
        PluginStoredRecord(
          enabled: true,
          version: PluginStoredVersion(
            directoryName: 'v_00000000-0000-0000-0000-00000000000$index',
            manifest: declarations[index],
          ),
        ),
    ]);
    final manager = PluginManager(
      root: Directory.systemTemp,
      appVersion: '6.0.0-beta3',
      catalog: PluginNodeCatalog(),
      storage: storage,
      runtime: const UnavailablePluginRuntime(),
    );
    addTearDown(manager.dispose);
    await manager.initialize();
    await manager.setFeatureEnabled(true, runtimeAvailable: false);
    expect(manager.isActive('org.example.language'), isTrue);
    expect(manager.isActive('org.example.wasm'), isFalse);
    expect(manager.plugin('org.example.wasm')!.enabled, isTrue);
    await manager.setFeatureEnabled(false);
    expect(manager.isActive('org.example.language'), isFalse);
  });

  test(
    'invalid language contribution is rejected before installation',
    () async {
      final manager = PluginManager(
        root: Directory.systemTemp,
        appVersion: '6.0.0-beta3',
        catalog: PluginNodeCatalog(),
        runtime: const UnavailablePluginRuntime(),
      );
      addTearDown(manager.dispose);
      final json = manifest();
      json['language_packs'] = [
        {
          'kind': 'ffmpegpp.language',
          'schema_version': 1,
          'locale': 'ja',
          'name': 'Japanese',
          'strings': {'navProjects': false},
        },
      ];
      await expectLater(
        manager.inspectPackage(package(json)),
        throwsFormatException,
      );
    },
  );
}
