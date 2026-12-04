import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/audio_visualization.dart';
import 'package:ffmpegpp_gui/services/task_process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _audio(double duration) => {
  'format': {'duration': '$duration'},
  'streams': [
    {'codec_type': 'audio', 'sample_rate': '48000', 'channels': 2},
  ],
};

class _FinishedProcess implements Process {
  _FinishedProcess(this.text);
  final String text;
  @override
  Future<int> get exitCode async => 0;
  @override
  Stream<List<int>> get stdout => Stream.value(utf8.encode(text));
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  int get pid => 1;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
  @override
  IOSink get stdin => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('whole-audio picture buffers are bounded before allocation', () {
    expect(AudioVisualization.estimateBufferedBytes(_audio(1)), 768000);
    expect(
      () => AudioVisualization.estimateBufferedBytes(_audio(3600)),
      throwsFormatException,
    );
    final unknown = _audio(1);
    (unknown['streams'] as List).single.remove('sample_rate');
    expect(
      () => AudioVisualization.estimateBufferedBytes(unknown),
      throwsFormatException,
    );
    expect(
      () => AudioVisualization.estimateBufferedBytes(_audio(double.nan)),
      throwsFormatException,
    );
  });

  test('only the selected first audio stream contributes to a picture', () {
    final probe = _audio(1);
    (probe['streams'] as List).add({
      'codec_type': 'audio',
      'sample_rate': '384000',
      'channels': 32,
      'duration': '3600',
    });
    expect(AudioVisualization.estimateBufferedBytes(probe), 768000);
  });

  test(
    'stream time-base and duration tags remain usable for audio-only sources',
    () {
      for (final timing in [
        {'duration_ts': 48000, 'time_base': '1/48000'},
        {
          'tags': {'DURATION': '00:00:01.000'},
        },
      ]) {
        final probe = _audio(0);
        (probe['streams'] as List).single.addAll(timing);
        expect(AudioVisualization.estimateBufferedBytes(probe), 768000);
      }
    },
  );

  for (final format in ['gbrpf32le', 'gbrapf32le', 'grayf32le']) {
    test('float32 $format reverse frames cannot bypass admission', () {
      final timeline = VideoTimeline.fromProbe({
        'format': {'duration': '10'},
        'streams': [
          {
            'index': 0,
            'codec_type': 'video',
            'duration': '10',
            'width': format.startsWith('gray') ? 1024 : 512,
            'height': format.startsWith('gray') ? 1024 : 512,
            'pix_fmt': format,
            'avg_frame_rate': '10/1',
            'nb_frames': '100',
          },
        ],
      });
      expect(timeline.estimateReverseBufferedBytes, throwsFormatException);
    });
  }

  for (final action in ['audio_waveform', 'audio_spectrum']) {
    for (final oversized in [false, true]) {
      test(
        '$action ${oversized ? 'rejects excessive buffering' : 'still publishes a short input'}',
        () async {
          final directory = await Directory.systemTemp.createTemp(
            'ffmpegpp-audio-budget-',
          );
          final input = File('${directory.path}/input.wav')
            ..writeAsStringSync('fixture');
          final output = '${directory.path}/output.png';
          final probePath = File('${directory.path}/probe')
            ..writeAsStringSync('');
          var launches = 0;
          final finished = Completer<TaskStatus>();
          final state = AppState()
            ..config.ffprobePath = probePath.path
            ..setTaskProcessRunnerForTest(
              TaskProcessRunner(
                starter: (executable, args) async {
                  if (executable == probePath.path) {
                    return _FinishedProcess(
                      jsonEncode(_audio(oversized ? 3600 : 1)),
                    );
                  }
                  launches++;
                  await File(args.last).writeAsString('new image');
                  return _FinishedProcess('');
                },
              ),
            )
            ..onTaskFinished = (_, status) => finished.complete(status);
          try {
            state.addTaskForTest(
              TaskInfo(
                id: action,
                videoId: 'media',
                filename: 'input.wav',
                inputPath: input.path,
                outputPath: output,
                config: TranscodeConfig(),
                pipelineCalls: [
                  BackendCall(
                    action: action,
                    params: {'input': input.path, 'output': output},
                  ),
                ],
              ),
            );
            await state.processNextTask();
            expect(
              await finished.future.timeout(const Duration(seconds: 5)),
              oversized ? TaskStatus.failed : TaskStatus.completed,
            );
            expect(launches, oversized ? 0 : 1);
            if (oversized) {
              expect(state.tasks.single.error, contains('256 MiB'));
              expect(File(output).existsSync(), isFalse);
            } else {
              expect(File(output).readAsStringSync(), 'new image');
            }
          } finally {
            state.dispose();
            await directory.delete(recursive: true);
          }
        },
      );
    }
  }
}
