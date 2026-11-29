import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/services/quick_config_pipeline.dart';
import 'package:ffmpegpp_gui/services/saved_config_application.dart';
import 'package:flutter_test/flutter_test.dart';

QuickConfig _preset(Map<String, dynamic> filters) => QuickConfig(
  id: 'legacy-image',
  fileType: QuickFileType.image,
  items: [QuickConfigItem(key: 'filters', params: filters)],
);

void main() {
  for (final unsupported in [
    {'contrast': 1.5},
    {'saturation': 0.5},
    {'contrast': 1.5, 'saturation': 0.5},
  ]) {
    test('brightness does not conceal unmapped $unsupported filters', () {
      final preset = _preset({'brightness': 0.2, ...unsupported});
      final result = buildGraphFromQuickConfig(preset, isZh: false);
      expect(
        result.graph.nodes.any(
          (node) => node.type == PipelineStepType.imageBrightness,
        ),
        isTrue,
      );
      expect(result.skippedNotes, isNotEmpty);
      expect(
        () => buildApplicableQuickConfigGraph(preset, isZh: false),
        throwsFormatException,
      );
      expect(
        () => SavedConfigChoice.quick(
          preset,
        ).prepare(VideoFile.fromFilepath('/photo.png'), isZh: false),
        throwsFormatException,
      );
    });
  }

  test('a brightness-only preset remains fully applicable', () {
    final graph = buildApplicableQuickConfigGraph(
      _preset({'brightness': 0.2, 'contrast': 1.0, 'saturation': 1.0}),
      isZh: false,
    );
    final node = graph.nodes.singleWhere(
      (node) => node.type == PipelineStepType.imageBrightness,
    );
    expect(node.params['brightness'], 0.2);
  });
}
