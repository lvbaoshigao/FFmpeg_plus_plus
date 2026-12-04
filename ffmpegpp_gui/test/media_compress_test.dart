import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/models/node_picker_options.dart';
import 'package:ffmpegpp_gui/services/graph_executor.dart';
import 'package:ffmpegpp_gui/services/quick_config_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

PipelineNode _compress(String media, {Object? level = 'balanced'}) =>
    PipelineNode(
      id: 'compress',
      type: PipelineStepType.mediaCompress,
      params: {'media_type': media, 'level': level},
    );

PipelineGraph _graph(
  List<PipelineNode> processors, {
  String media = 'video',
  String format = 'keep',
}) {
  final nodes = [
    PipelineNode(
      id: 'source',
      type: PipelineStepType.start,
      params: {'file_media_type': media},
    ),
    ...processors,
    PipelineNode(
      id: 'output',
      type: PipelineStepType.output,
      params: {'format': format},
    ),
  ];
  return PipelineGraph(
    nodes: nodes,
    connections: [
      for (var i = 1; i < nodes.length; i++)
        PipelineConnection(
          id: 'edge-$i',
          fromNodeId: nodes[i - 1].id,
          toNodeId: nodes[i].id,
        ),
    ],
  );
}

void main() {
  group('media compression model', () {
    test(
      'defaults and names survive serialization without changing old indices',
      () {
        final node = PipelineNode(
          id: 'compress',
          type: PipelineStepType.mediaCompress,
        );
        final step = PipelineStep(
          id: 'step',
          type: PipelineStepType.mediaCompress,
        );
        expect(node.params, {'level': 'balanced'});
        expect(step.params, {'level': 'balanced'});
        expect(node.label, '体积压缩');
        expect(step.label, node.label);
        expect(node.labelEn, 'Media Compression');
        expect(step.labelEn, node.labelEn);
        expect(node.mediaKind, isNull);
        expect(node.inputTypes, isEmpty);
        expect(node.outputType, isNull);
        expect(PipelineStepType.output.index, 37);
        expect(
          PipelineStepType.mediaCompress.index,
          PipelineStepType.plugin.index + 1,
        );
        expect(PipelineNode.fromJson(node.toJson()).params, node.params);
        expect(nodePickerCategoryFor(node.type), NodePickerCategory.generic);
        expect(nodePickerGenericTypes, contains(node.type));
      },
    );

    test(
      'adopts each media type and preserves the level across explicit changes',
      () {
        final node = PipelineNode(
          id: 'compress',
          type: PipelineStepType.mediaCompress,
        );
        for (final kind in MediaType.values) {
          node.setGenericMediaType(kind);
          node.params['level'] = 'strong';
          expect(node.inputTypes, {kind});
          expect(node.outputType, kind);
          final copy = PipelineNode.fromJson(node.toJson());
          expect(copy.mediaKind, kind);
          expect(copy.params['level'], 'strong');
          node.params['output_format'] = 'mp4';
          node.setGenericMediaType(kind);
          expect(node.params, {'media_type': kind.name, 'level': 'strong'});
        }
        node.params.remove('media_type');
        node.adoptGenericMediaType(MediaType.audio);
        node.adoptGenericMediaType(MediaType.video);
        expect(node.mediaKind, MediaType.audio);
      },
    );

    test(
      'quick configuration offers and infers compression for every media type',
      () {
        for (final fileType in QuickFileType.values) {
          expect(
            availableQuickNodeTypes(fileType),
            contains(PipelineStepType.mediaCompress),
          );
          final node = createQuickConfigNode(
            PipelineStepType.mediaCompress,
            MediaType.values.byName(fileType.name),
          );
          expect(node.params, {
            'level': 'balanced',
            'media_type': fileType.name,
          });
          final config = QuickConfig(
            id: 'quick',
            fileType: fileType,
            nodes: [node],
          );
          final graph = buildGraphFromQuickConfig(config, isZh: false).graph;
          expect(GraphExecutor.validateGraph(graph), isEmpty);
          final restored = quickConfigFromGraph(
            graph: graph,
            fileType: fileType,
          );
          expect(restored.nodes!.single.params, node.params);
        }
      },
    );
  });

  group('media compression execution', () {
    for (final (media, extension) in [
      ('video', 'mkv'),
      ('video', 'MOV'),
      ('video', 'avi'),
      ('video', 'webm'),
      ('video', 'mp4'),
      ('image', 'jpeg'),
      ('image', 'JPG'),
      ('image', 'png'),
      ('image', 'tiff'),
      ('image', 'bmp'),
      ('image', 'webp'),
      ('audio', 'flac'),
      ('audio', 'wav'),
      ('audio', 'opus'),
      ('audio', 'ogg'),
      ('audio', 'm4a'),
      ('audio', 'mp3'),
    ]) {
      test(
        'preserves $media .$extension despite retained output format settings',
        () {
          final graph = _graph([_compress(media)], media: media, format: 'mp4');
          expect(GraphExecutor.validateGraph(graph), isEmpty);
          final plan = GraphExecutor.resolvePlans(graph).single;
          expect(plan.steps.single.action, 'media_compress');
          final input = '/source/asset.$extension';
          final output = GraphExecutor.resolveOutputPath(
            plan,
            VideoFile(
              id: 'source',
              filepath: input,
              filename: 'asset.$extension',
              fileMediaType: MediaType.values.byName(media),
            ),
            AppConfig(defaultOutputDir: '/out'),
          );
          expect(output.replaceAll(r'\', '/'), '/out/asset.$extension');
          final call = GraphExecutor.buildBackendCalls(
            plan,
            input,
            output,
          )!.single;
          expect(call.action, 'media_compress');
          expect(call.params, {
            'input': input,
            'output': output,
            'level': 'balanced',
            'media_type': media,
          });
        },
      );
    }

    test(
      'preserves current converted format across intermediate files and cleanup',
      () {
        final graph = _graph(
          [
            PipelineNode(
              id: 'convert',
              type: PipelineStepType.mediaConvert,
              params: {'media_type': 'image', 'output_format': 'webp'},
            ),
            _compress('image', level: 'strong'),
            PipelineNode(
              id: 'brightness',
              type: PipelineStepType.imageBrightness,
            ),
          ],
          media: 'image',
          format: 'mp4',
        );
        expect(GraphExecutor.validateGraph(graph), isEmpty);
        final plan = GraphExecutor.resolvePlans(graph).single;
        final output = GraphExecutor.resolveOutputPath(
          plan,
          VideoFile(
            id: 'v',
            filepath: '/source/image.tiff',
            filename: 'image.tiff',
            fileMediaType: MediaType.image,
          ),
          AppConfig(defaultOutputDir: '/out'),
        );
        expect(output, '/out/image.webp');
        final calls = GraphExecutor.buildBackendCalls(
          plan,
          '/source/image.tiff',
          output,
        )!;
        final operations = calls
            .where((call) => call.action != '_cleanup')
            .toList();
        expect(operations.map((call) => call.action), [
          'image_convert',
          'media_compress',
          'image_brightness',
        ]);
        expect(
          operations.map((call) => call.params['output']),
          everyElement(endsWith('.webp')),
        );
        expect(operations[1].params['input'], operations[0].params['output']);
        expect(operations[2].params['input'], operations[1].params['output']);
        expect(operations[1].params['level'], 'strong');
        expect(operations.last.params['output'], output);
        expect(
          calls
              .where((call) => call.action == '_cleanup')
              .map((call) => call.params['path']),
          unorderedEquals(
            operations.take(2).map((call) => call.params['output']),
          ),
        );
      },
    );

    test('uses the current audio container after explicit conversion', () {
      final graph = _graph(
        [
          PipelineNode(
            id: 'convert',
            type: PipelineStepType.audioConvert,
            params: {'audio_codec': 'flac', 'output_format': 'flac'},
          ),
          _compress('audio', level: 'light'),
        ],
        media: 'audio',
        format: 'mp3',
      );
      final plan = GraphExecutor.resolvePlans(graph).single;
      final output = GraphExecutor.resolveOutputPath(
        plan,
        VideoFile(
          id: 'v',
          filepath: '/source/song.wav',
          filename: 'song.wav',
          fileMediaType: MediaType.audio,
        ),
        AppConfig(defaultOutputDir: '/out'),
      );
      expect(output, '/out/song.flac');
      final calls = GraphExecutor.buildBackendCalls(
        plan,
        '/source/song.wav',
        output,
      )!;
      final compression = calls.firstWhere(
        (call) => call.action == 'media_compress',
      );
      expect(compression.params['input'], endsWith('.flac'));
      expect(compression.params['output'], output);
      expect(compression.params['level'], 'light');
    });

    for (final convertType in [PipelineStepType.mediaConvert, PipelineStepType.avProcess]) {
      for (final compressFirst in [false, true]) {
        test(
          'video conversion ${compressFirst ? 'after' : 'before'} compression selects the output container ($convertType)',
          () {
            final convert = PipelineNode(
              id: 'video-convert',
              type: convertType,
              params: convertType == PipelineStepType.mediaConvert
                  ? {
                      'media_type': 'video',
                      'video_codec': 'h264',
                      'audio_codec': 'aac',
                    }
                  : {'video_codec': 'h264', 'audio_codec': 'aac'},
            );
            final compress = PipelineNode(
              id: 'video-compress',
              type: PipelineStepType.mediaCompress,
              params: {'media_type': 'video', 'level': 'balanced'},
            );
            final graph = _graph(
              compressFirst ? [compress, convert] : [convert, compress],
              format: 'mp4',
            );
            expect(GraphExecutor.validateGraph(graph), isEmpty);
            final plan = GraphExecutor.resolvePlans(graph).single;
            final output = GraphExecutor.resolveOutputPath(
              plan,
              VideoFile(
                id: 'v',
                filepath: '/source/movie.webm',
                filename: 'movie.webm',
                fileMediaType: MediaType.video,
              ),
              AppConfig(defaultOutputDir: '/out'),
            );
            expect(output, '/out/movie.mp4');
            final calls = GraphExecutor.buildBackendCalls(
              plan,
              '/source/movie.webm',
              output,
            )!;
            final transcode = calls.singleWhere(
              (call) => call.action == 'transcode',
            );
            final compression = calls.singleWhere(
              (call) => call.action == 'media_compress',
            );
            expect(transcode.params['output'], endsWith('.mp4'));
            if (compressFirst) {
              expect(compression.params['input'], '/source/movie.webm');
              expect(compression.params['output'], endsWith('.webm'));
              expect(transcode.params['input'], compression.params['output']);
            } else {
              expect(transcode.params['input'], '/source/movie.webm');
              expect(compression.params['input'], transcode.params['output']);
              expect(compression.params['output'], output);
            }
          },
        );
      }
    }

    test(
      'two video compressions around explicit conversion carry the selected container',
      () {
        final graph = _graph(
          [
            PipelineNode(
              id: 'compress-before',
              type: PipelineStepType.mediaCompress,
              params: {'media_type': 'video', 'level': 'light'},
            ),
            PipelineNode(
              id: 'convert',
              type: PipelineStepType.mediaConvert,
              params: {
                'media_type': 'video',
                'video_codec': 'h264',
                'audio_codec': 'aac',
              },
            ),
            PipelineNode(
              id: 'compress-after',
              type: PipelineStepType.mediaCompress,
              params: {'media_type': 'video', 'level': 'strong'},
            ),
          ],
          format: 'mp4',
        );
        final plan = GraphExecutor.resolvePlans(graph).single;
        final output = GraphExecutor.resolveOutputPath(
          plan,
          VideoFile(
            id: 'v',
            filepath: '/source/movie.webm',
            filename: 'movie.webm',
            fileMediaType: MediaType.video,
          ),
          AppConfig(defaultOutputDir: '/out'),
        );
        expect(output, '/out/movie.mp4');
        final calls = GraphExecutor.buildBackendCalls(
          plan,
          '/source/movie.webm',
          output,
        )!;
        final compressions = calls
            .where((call) => call.action == 'media_compress')
            .toList();
        final transcode = calls.singleWhere(
          (call) => call.action == 'transcode',
        );
        expect(compressions, hasLength(2));
        expect(compressions.first.params['input'], '/source/movie.webm');
        expect(compressions.first.params['output'], endsWith('.webm'));
        expect(transcode.params['input'], compressions.first.params['output']);
        expect(transcode.params['output'], endsWith('.mp4'));
        expect(compressions.last.params['input'], transcode.params['output']);
        expect(compressions.last.params['output'], output);
      },
    );

    test(
      'audio compression output format does not leak into earlier video conversion',
      () {
        final graph = _graph(
          [
            PipelineNode(
              id: 'video-convert',
              type: PipelineStepType.mediaConvert,
              params: {
                'media_type': 'video',
                'video_codec': 'h264',
                'audio_codec': 'aac',
              },
            ),
            PipelineNode(
              id: 'extract-audio',
              type: PipelineStepType.extractAudio,
              params: {'audio_codec': 'flac', 'output_format': 'flac'},
            ),
            PipelineNode(
              id: 'audio-compress',
              type: PipelineStepType.mediaCompress,
              params: {'media_type': 'audio', 'level': 'strong'},
            ),
          ],
          format: 'mp3',
        );
        expect(GraphExecutor.validateGraph(graph), isEmpty);
        final plan = GraphExecutor.resolvePlans(graph).single;
        final output = GraphExecutor.resolveOutputPath(
          plan,
          VideoFile(
            id: 'v',
            filepath: '/source/movie.webm',
            filename: 'movie.webm',
            fileMediaType: MediaType.video,
          ),
          AppConfig(defaultOutputDir: '/out'),
        );
        expect(output, '/out/movie.flac');
        final calls = GraphExecutor.buildBackendCalls(
          plan,
          '/source/movie.webm',
          output,
        )!;
        final transcode = calls.firstWhere(
          (call) => call.action == 'transcode',
        );
        final extraction = calls.firstWhere(
          (call) => call.action == 'extract_audio',
        );
        final compression = calls.firstWhere(
          (call) => call.action == 'media_compress',
        );
        expect(transcode.params['output'], endsWith('.mkv'));
        expect(extraction.params['input'], transcode.params['output']);
        expect(extraction.params['output'], endsWith('.flac'));
        expect(compression.params['input'], extraction.params['output']);
        expect(compression.params['output'], output);
      },
    );

    test(
      'corrects a direct output request without treating dotted parents as suffixes',
      () {
        final graph = _graph([_compress('image')], media: 'image');
        final plan = GraphExecutor.resolvePlans(graph).single;
        final call = GraphExecutor.buildBackendCalls(
          plan,
          '/source/photo.JPEG',
          '/out.v2/export',
        )!.single;
        expect(call.params['output'], '/out.v2/export.JPEG');
        expect(plan.warnings.join(), contains('.JPEG'));
      },
    );

    test(
      'rejects missing media types and invalid levels before backend execution',
      () {
        for (final level in ['extreme', 50, true]) {
          final node = _compress('video');
          final graph = _graph([node]);
          final plan = GraphExecutor.resolvePlans(graph).single;
          node.params['level'] = level;
          expect(
            GraphExecutor.validateGraph(graph).join(),
            contains('light / balanced / strong'),
          );
          expect(GraphExecutor.resolvePlans(graph), isEmpty);
          expect(
            GraphExecutor.buildBackendCalls(
              plan,
              '/source/movie.mkv',
              '/out/movie.mkv',
            ),
            isNull,
          );
          expect(plan.warnings.join(), contains('light / balanced / strong'));
        }
        final node = _compress('video');
        final graph = _graph([node]);
        final plan = GraphExecutor.resolvePlans(graph).single;
        node.params.remove('media_type');
        expect(GraphExecutor.validateGraph(graph).join(), contains('选择媒体类型'));
        expect(GraphExecutor.resolvePlans(graph), isEmpty);
        expect(
          GraphExecutor.buildBackendCalls(
            plan,
            '/source/movie.mkv',
            '/out/movie.mkv',
          ),
          isNull,
        );
        node.params['media_type'] = 12;
        expect(node.mediaKind, isNull);
      },
    );

    test(
      'rejects incompatible graph connections and source-overwriting paths',
      () {
        final graph = _graph([_compress('audio')], media: 'image');
        expect(GraphExecutor.validateGraph(graph).join(), contains('无法连接'));
        final image = _graph([_compress('image')], media: 'image');
        final plan = GraphExecutor.resolvePlans(image).single;
        expect(
          GraphExecutor.buildBackendCalls(
            plan,
            '/source/photo.jpeg',
            '/source/photo.mp4',
          ),
          isNull,
        );
        expect(plan.warnings.join(), contains('不能覆盖'));
        expect(
          GraphExecutor.buildBackendCalls(
            plan,
            '/source.v1/photo',
            '/out/photo.png',
          ),
          isNull,
        );
        expect(plan.warnings.join(), contains('缺少扩展名'));
      },
    );
  });
}
