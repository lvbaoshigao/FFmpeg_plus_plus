import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_contributions.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/plugins/plugin_sdk.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SDK manifests pass actual host models and contributions', () async {
    for (final example in [
      'audio-gain',
      'video-flip',
      'theme-ai',
      'media-toolkit',
    ]) {
      final source = File('../plugin_sdk/examples/$example/manifest.json');
      final manifest = PluginManifest.fromJson(
        jsonDecode(await source.readAsString()) as Map<String, dynamic>,
      );
      manifest.validateCompatibility('6.0.0-beta2');
      final config = AppConfig();
      for (final theme in manifest.themes) {
        final preset = PluginThemePreset.fromJson(theme);
        expect(preset.preview(config), isNotEmpty);
      }
      for (final data in manifest.aiConfigs) {
        final catalog = PluginAiCatalog.fromJson(data);
        final plan = catalog.preview(config);
        expect(plan.newProfileCount, 1);
        expect(plan.mergedProfileCount, 0);
        final applied = plan.applyTo(config);
        expect(applied.aiProfiles.last.enabled, isFalse);
        expect(applied.aiProfiles.last.apiKey, isEmpty);
      }
    }
  });

  test('public plugin compression fixture matches actual persisted models', () async {
    final fixture = jsonDecode(await File(
      '../docs/public/examples/plugin-media-compress.json',
    ).readAsString()) as Map<String, dynamic>;
    final graph = PipelineGraph.fromJson(fixture);
    expect(graph.toJson(), fixture);
    final plugin = graph.nodes.singleWhere((node) => node.type == PipelineStepType.plugin);
    expect(plugin.toJson()['type'], 'plugin');
    final manifest = PluginManifest.fromJson(jsonDecode(await File(
      '../plugin_sdk/examples/media-toolkit/manifest.json',
    ).readAsString()) as Map<String, dynamic>);
    final definition = manifest.nodes.singleWhere((node) => node.id == plugin.pluginNodeId);
    expect(plugin.params, PipelineNode.pluginParams(
      pluginId: manifest.id,
      pluginVersion: manifest.version,
      definition: definition,
    ));
    final compress = graph.nodes.singleWhere((node) => node.type == PipelineStepType.mediaCompress);
    expect(compress.params, {'media_type': 'video', 'level': 'balanced'});
    expect(PipelineNode.fromJson({
      'id': 'catalog-only', 'type': 'plugin:org.ffmpegpp.examples.media-toolkit/video_tone',
    }).type, PipelineStepType.unknown);
  });

  test('SDK ZIP exports every source asset byte for byte', () async {
    final zipBytes = await PluginSdk.createArchive();
    expect(zipBytes, isNotEmpty);
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final root = Directory.current.path;
    final sdk = Directory('$root/../plugin_sdk');
    final index = jsonDecode(
      await File('$root/assets/plugin_sdk/files.json').readAsString(),
    ) as List<dynamic>;
    expect(archive.files.map((file) => file.name).toSet(), index.toSet());
    for (final name in index.cast<String>()) {
      final file = archive.findFile(name);
      expect(file, isNotNull, reason: name);
      expect(
        file!.content,
        await File('${sdk.path}/$name').readAsBytes(),
        reason: name,
      );
    }
    expect(archive.findFile('include/ffmpegpp_plugin.h'), isNotNull);
    expect(archive.findFile('include/ffmpegpp_json.h'), isNotNull);
    expect(archive.findFile('include/ffmpegpp_ffmpeg.h'), isNotNull);
    for (final name in [
      'plugin.cpp',
      'filters.c',
      'filters.h',
      'build.json',
      'selftest.json',
      'manifest.json',
    ]) {
      expect(
        archive.findFile('examples/media-toolkit/$name'),
        isNotNull,
        reason: name,
      );
    }
    expect(archive.findFile('examples/audio-gain/plugin.c'), isNotNull);
    expect(archive.findFile('examples/video-flip/plugin.c'), isNotNull);
    expect(archive.findFile('tools/build_plugin.py'), isNotNull);
    expect(archive.findFile('schema/manifest.schema.json'), isNotNull);
    expect(archive.findFile('schema/request.schema.json'), isNotNull);
    expect(PluginSdk.archiveFileName, endsWith('.zip'));
  });
}
