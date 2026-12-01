import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/graph_executor.dart';
import 'package:flutter_test/flutter_test.dart';

PipelineNode _convert() => PipelineNode(
  id: 'convert',
  type: PipelineStepType.mediaConvert,
  params: {
    'media_type': 'video',
    'video_codec': 'h264',
    'audio_codec': 'aac',
    'encoder_mode': 'cpu',
  },
);

PipelineNode _compress(String id, String media) => PipelineNode(
  id: id,
  type: PipelineStepType.mediaCompress,
  params: {'media_type': media, 'level': 'balanced'},
);

PipelineGraph _graph(List<PipelineNode> operations, String format) {
  final nodes = [
    PipelineNode(
      id: 'source',
      type: PipelineStepType.start,
      params: {'file_media_type': 'video'},
    ),
    ...operations,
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
  TestWidgetsFlutterBinding.ensureInitialized();
  final library = Platform.environment['FFMPEGPP_TEST_LIBRARY'];
  final ffmpeg = Platform.environment['FFMPEGPP_MEDIA_TEST_FFMPEG'];
  final ffprobe = Platform.environment['FFMPEGPP_MEDIA_TEST_FFPROBE'];

  group(
    'real compression pipeline execution',
    () {
      late Directory directory;
      late String input;

      setUpAll(() async {
        directory = await Directory.systemTemp.createTemp(
          'ffmpegpp-compress-chain-',
        );
        input = '${directory.path}/source.webm';
        final generated = await Process.run(ffmpeg!, [
          '-hide_banner',
          '-loglevel',
          'error',
          '-y',
          '-f',
          'lavfi',
          '-i',
          'testsrc2=size=160x96:rate=12:duration=1',
          '-f',
          'lavfi',
          '-i',
          'sine=frequency=440:duration=1',
          '-c:v',
          'libvpx-vp9',
          '-deadline',
          'realtime',
          '-cpu-used',
          '8',
          '-b:v',
          '500k',
          '-c:a',
          'libopus',
          input,
        ]);
        expect(generated.exitCode, 0, reason: '${generated.stderr}');
      });

      tearDownAll(() async {
        if (directory.existsSync()) await directory.delete(recursive: true);
      });

      final cases = <(String, List<PipelineNode> Function(), String, String)>[
        (
          'conversion after compression',
          () => [_compress('compress', 'video'), _convert()],
          'mp4',
          'video',
        ),
        (
          'conversion before compression',
          () => [_convert(), _compress('compress', 'video')],
          'mp4',
          'video',
        ),
        (
          'conversion between compression steps',
          () => [
            _compress('first', 'video'),
            _convert(),
            _compress('last', 'video'),
          ],
          'mp4',
          'video',
        ),
        (
          'video conversion followed by audio compression',
          () => [
            _convert(),
            PipelineNode(
              id: 'extract',
              type: PipelineStepType.extractAudio,
              params: {'output_format': 'flac', 'audio_codec': 'flac'},
            ),
            _compress('compress', 'audio'),
          ],
          'mp3',
          'audio',
        ),
      ];
      for (var index = 0; index < cases.length; index++) {
        final (name, operations, requestedFormat, media) = cases[index];
        test(name, () async {
          final graph = _graph(operations(), requestedFormat);
          expect(GraphExecutor.validateGraph(graph), isEmpty);
          final plan = GraphExecutor.resolvePlans(graph).single;
          final output = GraphExecutor.resolveOutputPath(
            plan,
            VideoFile(
              id: 'video',
              filepath: input,
              filename: 'case-$index.webm',
              fileMediaType: MediaType.video,
            ),
            AppConfig(defaultOutputDir: directory.path),
          );
          expect(output, endsWith(media == 'audio' ? '.flac' : '.mp4'));
          final calls = GraphExecutor.buildBackendCalls(plan, input, output);
          expect(calls, isNotNull, reason: plan.warnings.join('; '));
          final finished = Completer<TaskStatus>();
          final state = AppState()
            ..config.ffmpegPath = ffmpeg!
            ..config.ffprobePath = ffprobe!
            ..onTaskFinished = (_, status) => finished.complete(status);
          try {
            await state.pythonProcess.start(library!);
            expect((await state.pythonProcess.waitForReady())['type'], 'ready');
            await state.backend.setPaths(
              ffmpeg: ffmpeg,
              ffprobe: ffprobe,
              tempDir: directory.path,
            );
            state.addTaskForTest(
              TaskInfo(
                id: 'chain-$index',
                videoId: 'video',
                filename: 'case-$index.webm',
                inputPath: input,
                outputPath: output,
                config: TranscodeConfig(),
                pipelineCalls: calls!,
              ),
            );
            await state.processNextTask();
            expect(
              await finished.future.timeout(const Duration(seconds: 45)),
              TaskStatus.completed,
              reason: state.tasks.single.error,
            );
            expect(state.tasks.single.outputPath, output);
            expect(await File(output).length(), greaterThan(0));
            final checked = await Process.run(ffprobe, [
              '-v',
              'error',
              '-show_streams',
              '-show_format',
              '-of',
              'json',
              output,
            ]);
            expect(checked.exitCode, 0, reason: '${checked.stderr}');
            final info =
                jsonDecode(checked.stdout as String) as Map<String, dynamic>;
            final streams = (info['streams'] as List)
                .cast<Map<String, dynamic>>();
            if (media == 'audio') {
              expect(streams, hasLength(1));
              expect(streams.single['codec_name'], 'flac');
              expect(info['format']['format_name'], 'flac');
            } else {
              expect(
                streams.firstWhere(
                  (s) => s['codec_type'] == 'video',
                )['codec_name'],
                'h264',
              );
              expect(info['format']['format_name'], contains('mp4'));
            }
          } finally {
            await state.pythonProcess.shutdown();
            state.dispose();
            for (final call in calls!.where(
              (call) => call.action == '_cleanup',
            )) {
              final temporary = File(call.params['path'] as String);
              if (temporary.existsSync()) await temporary.delete();
            }
          }
        }, timeout: const Timeout(Duration(seconds: 60)));
      }
    },
    skip: library == null || ffmpeg == null || ffprobe == null
        ? 'Set FFMPEGPP_TEST_LIBRARY and FFMPEGPP_MEDIA_TEST_FFMPEG/FFPROBE for real execution.'
        : false,
  );
}
