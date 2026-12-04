import 'dart:async';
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

PipelineGraph _graph(LogicBlock block) => PipelineGraph(
  nodes: [
    PipelineNode(id: 'source', type: PipelineStepType.start),
    PipelineNode(id: 'edit', type: PipelineStepType.videoFilter),
    PipelineNode(id: 'output', type: PipelineStepType.output),
  ],
  connections: [
    PipelineConnection(id: 'in', fromNodeId: 'source', toNodeId: 'edit'),
    PipelineConnection(id: 'out', fromNodeId: 'edit', toNodeId: 'output'),
  ],
  logicBlocks: [block],
);

void main() {
  for (final useVariables in [false, true]) {
    test(
      'preserves every final loop output (variables: $useVariables)',
      () async {
        final root = await Directory.systemTemp.createTemp('loop_outputs_');
        final state = _State();
        addTearDown(() async {
          state.dispose();
          await root.delete(recursive: true);
        });
        final input = await File('${root.path}/source.bin')
            .writeAsString('source');
        final template = useVariables
            ? '${root.path}/result_{i}.bin'
            : '${root.path}/result.bin';
        state.addTaskForTest(
          TaskInfo(
            id: 'loop',
            videoId: 'source',
            filename: 'source.bin',
            inputPath: input.path,
            outputPath: template,
            config: TranscodeConfig(),
            pipelineCalls: [
              BackendCall(
                action: '_file_copy',
                params: {
                  'input': input.path,
                  'output': '${root.path}/middle.bin',
                },
                blockId: 'loop',
                loopCount: 3,
              ),
              BackendCall(
                action: '_file_copy',
                params: {
                  'input': '${root.path}/middle.bin',
                  'output': template,
                },
                blockId: 'loop',
                loopCount: 3,
              ),
              BackendCall(
                action: '_cleanup',
                params: {'path': '${root.path}/middle.bin'},
              ),
            ],
          ),
        );
        final drained = Completer<void>();
        state.addListener(() {
          if (!state.processing && !drained.isCompleted) drained.complete();
        });
        await state.processNextTask();
        await drained.future.timeout(const Duration(seconds: 5));

        expect(state.tasks.single.status, TaskStatus.completed);
        for (var iteration = 1; iteration <= 3; iteration++) {
          final output = useVariables
              ? '${root.path}/result_$iteration.bin'
              : iteration == 3
              ? '${root.path}/result.bin'
              : '${root.path}/result_loop_$iteration.bin';
          expect(await File(output).exists(), isTrue, reason: output);
          expect(await File(output).readAsString(), 'source');
        }
        expect(
          root.listSync().whereType<File>().map(
            (file) => file.uri.pathSegments.last,
          ),
          isNot(contains(startsWith('middle'))),
        );
      },
    );
  }

  test('unknown logic blocks are rejected instead of executed', () {
    final graph = _graph(
      LogicBlock(
        id: 'unknown-block',
        type: LogicBlockType.unknown,
        childNodeIds: ['edit'],
        params: {'onError': 'continue'},
      ),
    );
    expect(GraphExecutor.resolvePlans(graph), isEmpty);
  });

  for (final type in LogicBlockType.values.where(
    (type) => type != LogicBlockType.unknown,
  )) {
    test('preserves failure policy for a single-round $type block', () {
      final graph = _graph(
        LogicBlock(
          id: 'block',
          type: type,
          childNodeIds: ['edit'],
          params: {
            'count': 1,
            'retries': 2,
            'onError': 'continue',
            'condField': 'extension',
            'condValue': 'mp4',
          },
        ),
      );
      final calls = GraphExecutor.buildBackendCalls(
        GraphExecutor.resolvePlans(graph).single,
        '/input.mp4',
        '/output.mp4',
      )!;

      final call = calls.singleWhere((call) => call.action != '_cleanup');
      expect(call.loopCount, 1);
      expect(call.retries, 2);
      expect(call.errorPolicy, 'continue');
      expect(call.blockId, 'block');
    });
  }

  test('retains the range base when a loop has one iteration', () {
    final graph = _graph(
      LogicBlock(
        id: 'range',
        type: LogicBlockType.loop,
        childNodeIds: ['edit'],
        params: {'countMode': 'range', 'from': 7, 'to': 7, 'step': 2},
      ),
    );
    final call = GraphExecutor.buildBackendCalls(
      GraphExecutor.resolvePlans(graph).single,
      '/input.mp4',
      '/output.mp4',
    )!.singleWhere((call) => call.action != '_cleanup');
    expect(call.loopCount, 1);
    expect(call.loopIndexBase, 7);
    expect(call.loopIndexStep, 2);
  });

  test('substitutes variables in a one-iteration task without mutating its snapshot', () async {
    final root = await Directory.systemTemp.createTemp('one_round_');
    final state = _State();
    addTearDown(() async {
      state.dispose();
      await root.delete(recursive: true);
    });
    final input = await File('${root.path}/source.bin').writeAsString('source');
    final template = '${root.path}/result_{i:03}_{i0}_{n}.bin';
    final call = BackendCall(
      action: '_file_copy',
      params: {'input': input.path, 'output': template},
      blockId: 'range',
      loopIndexBase: 7,
      loopIndexStep: 2,
    );
    state.addTaskForTest(
      TaskInfo(
        id: 'one-round',
        videoId: 'source',
        filename: 'source.bin',
        inputPath: input.path,
        outputPath: template,
        config: TranscodeConfig(),
        pipelineCalls: [call],
      ),
    );
    final drained = Completer<void>();
    state.addListener(() {
      if (!state.processing && !drained.isCompleted) drained.complete();
    });
    await state.processNextTask();
    await drained.future.timeout(const Duration(seconds: 5));

    expect(state.tasks.single.status, TaskStatus.completed);
    expect(state.tasks.single.outputPath, '${root.path}/result_007_0_1.bin');
    expect(
      await File('${root.path}/result_007_0_1.bin').readAsString(),
      'source',
    );
    expect(call.params['output'], template);
  });
}
