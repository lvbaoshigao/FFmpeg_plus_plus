import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/plugins/plugin_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'feature advertisement is immutable, deterministic and contains implemented versions',
    () {
      expect(PluginHostCapabilities.supported, pluginSupportedCapabilities);
      expect(PluginHostCapabilities.supported, {
        'settings.v1',
        'default_color.v1',
        'file_context.v1',
        'optional_output.v1',
        'connection_rules.v1',
        'theme_wallpaper.v1',
      });
      expect(
        () => PluginHostCapabilities.supported.add('shell.v1'),
        throwsUnsupportedError,
      );
      final first = PluginHostCapabilities.toJson();
      (first['capabilities'] as List).clear();
      expect(PluginHostCapabilities.toJson()['capabilities'], hasLength(6));
      final actual = PluginHostCapabilities.toJson()['capabilities'] as List;
      expect(actual, [...actual]..sort());
    },
  );
}
