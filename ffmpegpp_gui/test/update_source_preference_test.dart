import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('update source defaults to automatic and round-trips', () {
    final config = AppConfig();
    expect(config.updateSource, 'automatic');
    expect(AppConfig.fromJson(config.toJson()).updateSource, 'automatic');
  });

  test('only supported update-source selections persist', () {
    for (final source in ['automatic', 'github', 'lanzou']) {
      final config = AppConfig.fromJson({'update_source': source});
      expect(config.updateSource, source);
      expect(AppConfig.fromJson(config.toJson()).updateSource, source);
      expect(UpdateSourceChoice.parse(source).name, source);
    }
  });

  test('unknown or malformed source safely falls back to automatic', () {
    for (final source in ['', 'mirror', 5, null]) {
      final config = AppConfig.fromJson({'update_source': source});
      expect(config.updateSource, 'automatic');
      expect(
        UpdateSourceChoice.parse(source is String ? source : null),
        UpdateSourceChoice.automatic,
      );
    }
  });
}
