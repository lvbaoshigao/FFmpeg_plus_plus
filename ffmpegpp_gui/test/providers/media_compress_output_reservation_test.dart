import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/graph_executor.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryConfig extends ConfigService {
  @override
  Future<void> saveTaskHistory(List<Map<String, dynamic>> entries) async {}
}

class _State extends AppState {
  final _memory = _MemoryConfig();
  @override
  ConfigService get configService => _memory;
}

PipelineGraph _graph({
  String? name,
  bool loop = false,
  bool skippedConversion = false,
}) {
  final source = PipelineNode(
    id: 'source',
    type: PipelineStepType.start,
    params: {'file_media_type': 'video'},
  );
  final compress = PipelineNode(
    id: 'compress',
    type: PipelineStepType.mediaCompress,
    params: {'media_type': 'video', 'level': 'balanced'},
  );
  final nodes = [
    source,
    if (skippedConversion)
      PipelineNode(
        id: 'convert',
        type: PipelineStepType.mediaConvert,
        params: {
          'media_type': 'video',
          'video_codec': 'h264',
          'audio_codec': 'aac',
        },
      ),
    compress,
    PipelineNode(
      id: 'output',
      type: PipelineStepType.output,
      params: {
        'format': skippedConversion ? 'mp4' : 'keep',
        if (name != null) 'naming_mode': 'custom',
        if (name != null) 'naming_value': name,
      },
    ),
  ];
  final edges = [
    for (var i = 1; i < nodes.length; i++)
      PipelineConnection(
        id: 'edge-$i',
        fromNodeId: nodes[i - 1].id,
        toNodeId: nodes[i].id,
      ),
  ];
  if (skippedConversion) {
    nodes.add(
      PipelineNode(
        id: 'disabled',
        type: PipelineStepType.start,
        gateType: 'const0',
      ),
    );
    edges.add(
      PipelineConnection(
        id: 'control',
        fromNodeId: 'disabled',
        toNodeId: 'convert',
        kind: 'control',
      ),
    );
  }
  return PipelineGraph(
    nodes: nodes,
    connections: edges,
    logicBlocks: [
      if (loop)
        LogicBlock(
          id: 'loop',
          type: LogicBlockType.loop,
          childNodeIds: ['compress'],
          params: {'count': 2},
        ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late _State state;

  setUp(() async {
    root = await Directory.systemTemp.createTemp(
      'compress-output-reservation-',
    );
    state = _State()..config.defaultOutputDir = root.path;
  });
  tearDown(() async {
    state.dispose();
    if (root.existsSync()) await root.delete(recursive: true);
  });

  void enqueue(PipelineGraph graph) {
    expect(GraphExecutor.validateGraph(graph), isEmpty);
    state.addGraphTasksForTest(
      VideoFile(
        id: 'source',
        filepath: '${root.path}/input/movie.webm',
        filename: 'movie.webm',
        fileMediaType: MediaType.video,
        pipelineGraph: graph,
      ),
    );
  }

  test(
    'reserves an existing derived final-loop output before queuing',
    () async {
      final existing = await File(
        '${root.path}/movie_loop_1.webm',
      ).writeAsString('keep');
      enqueue(_graph(loop: true));
      final task = state.tasks.single;
      expect(task.outputPath, '${root.path}/movie_2.webm');
      final tail = task.pipelineCalls!.lastWhere(
        (call) => call.action != '_cleanup',
      );
      expect(tail.params['output'], task.outputPath);
      expect(tail.loopCount, 2);
      expect(await existing.readAsString(), 'keep');
    },
  );

  test('reserves derived outputs of an already queued loop', () {
    state.addTaskForTest(
      TaskInfo(
        id: 'queued',
        videoId: 'old',
        filename: 'movie.webm',
        inputPath: '${root.path}/input/movie.webm',
        outputPath: '${root.path}/movie.webm',
        config: TranscodeConfig(),
        pipelineCalls: [
          BackendCall(
            action: 'media_compress',
            params: {
              'input': '/input.webm',
              'output': '${root.path}/movie.webm',
            },
            blockId: 'old-loop',
            loopCount: 2,
          ),
        ],
      ),
    );
    enqueue(_graph(name: 'movie_loop_1'));
    expect(state.tasks.last.outputPath, '${root.path}/movie_loop_1_2.webm');
  });

  test(
    'reserves substituted loop names as well as the literal template',
    () async {
      final existing = await File(
        '${root.path}/movie_1.webm',
      ).writeAsString('keep');
      enqueue(_graph(name: 'movie_{i}', loop: true));
      expect(state.tasks.single.outputPath, '${root.path}/movie_{i}_2.webm');
      expect(await existing.readAsString(), 'keep');
    },
  );

  test(
    'reserves the actual extension after a gated conversion is skipped',
    () async {
      final existing = await File(
        '${root.path}/movie.webm',
      ).writeAsString('keep');
      enqueue(_graph(skippedConversion: true));
      final task = state.tasks.single;
      expect(task.outputPath, '${root.path}/movie_2.webm');
      final tail = task.pipelineCalls!.lastWhere(
        (call) => call.action != '_cleanup',
      );
      expect(tail.action, 'media_compress');
      expect(tail.params['output'], task.outputPath);
      expect(await existing.readAsString(), 'keep');
    },
  );
}
