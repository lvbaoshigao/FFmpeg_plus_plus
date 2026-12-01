import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_file_context.dart';
import 'package:ffmpegpp_gui/services/backend_client.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('design placeholders do not invent paths or current metadata', () {
    expect(PluginFileContext.design().toJson(), {
      'schema_version': 1,
      'phase': 'design',
      'source': null,
      'input': null,
    });
    final source = VideoFile(
      id: 'source',
      filepath: '/private/source.MP4',
      filename: 'source.MP4',
      parsed: true,
      width: 1920,
      height: 1080,
      duration: 4,
      sizeMb: 1,
      codec: 'h264',
    );
    final context = PluginFileContext.design(source: source).toJson();
    expect(context['input'], isNull);
    expect(context['source']['width'], 1920);
    expect(context['source']['extension'], 'mp4');
    expect(context.toString(), isNot(contains('/private')));
    expect(
      PluginFileContext.design(
        source: source,
        inputIsSource: true,
      ).toJson()['input']['provenance'],
      'current',
    );
  });

  test('unparsed metadata stays null instead of reporting zero', () {
    final context = PluginFileContext.design(
      source: VideoFile.fromFilepath('/private/unknown.mp4'),
    ).toJson()['source'];
    expect(context['media_type'], isNull);
    expect(context['size_bytes'], isNull);
    expect(context['duration_seconds'], isNull);
    expect(context['width'], isNull);
    expect(context['video_codec'], isNull);
  });

  test('execution stats and probes source and current separately', () async {
    final dir = await Directory.systemTemp.createTemp('fpp-context-');
    addTearDown(() => dir.delete(recursive: true));
    final source = await File('${dir.path}/source.mp4').writeAsBytes([1, 2, 3]);
    final current = await File('${dir.path}/current.wav').writeAsBytes([1, 2]);
    final probed = <String>[];
    final context = await PluginFileContext.forExecution(
      sourcePath: source.path,
      inputPath: current.path,
      inputMediaType: 'video',
      probe: (path) async {
        probed.add(path);
        return {
          'success': true,
          'data': path == source.path
              ? {
                  'media_type': 'video',
                  'duration': 9.0,
                  'width': 1920,
                  'height': 1080,
                  'codec': 'h264',
                }
              : {
                  'media_type': 'audio',
                  'duration': 2.0,
                  'width': 0,
                  'codec': 'N/A',
                  'audio_codec': 'pcm_s16le',
                },
        };
      },
    );
    final json = context.toJson();
    expect(probed, [current.path, source.path]);
    expect(json['source']['size_bytes'], 3);
    expect(json['source']['duration_seconds'], 9);
    expect(json['input']['size_bytes'], 2);
    expect(json['input']['duration_seconds'], 2);
    expect(json['input']['media_type'], 'audio');
    expect(json['input']['width'], isNull);
    expect(json['input']['video_codec'], isNull);
    expect(json['input']['audio_codec'], 'pcm_s16le');
    expect(json.toString(), isNot(contains(dir.path)));
  });

  test('probe failure leaves unknown fields but missing input fails', () async {
    final dir = await Directory.systemTemp.createTemp('fpp-context-');
    addTearDown(() => dir.delete(recursive: true));
    final input = await File('${dir.path}/input.bin').writeAsBytes([1]);
    final context = await PluginFileContext.forExecution(
      sourcePath: '${dir.path}/missing',
      inputPath: input.path,
      inputMediaType: 'video',
      probe: (_) async => throw StateError('probe unavailable'),
    );
    expect(context.source, isNull);
    expect(context.input!['duration_seconds'], isNull);
    expect(context.input!['media_type'], isNull);
    await expectLater(
      PluginFileContext.forExecution(
        sourcePath: input.path,
        inputPath: '${dir.path}/missing',
      ),
      throwsFormatException,
    );
  });

  test(
    'a file changed during probe drops stale measured media fields',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'fpp-context-changing-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final input = await File('${dir.path}/input.wav').writeAsBytes([1]);
      final context = await PluginFileContext.forExecution(
        sourcePath: input.path,
        inputPath: input.path,
        probe: (_) async {
          await input.writeAsBytes([1, 2]);
          return {
            'success': true,
            'data': {'duration': 99, 'width': 1920},
          };
        },
      );
      expect(context.input!['size_bytes'], 2);
      expect(context.input!['duration_seconds'], isNull);
      expect(context.input!['width'], isNull);
    },
  );

  test(
    'disappeared input and cancellation during probe reject stale context',
    () async {
      final dir = await Directory.systemTemp.createTemp('fpp-context-');
      addTearDown(() => dir.delete(recursive: true));
      final input = await File('${dir.path}/input.wav').writeAsBytes([1]);
      await expectLater(
        PluginFileContext.forExecution(
          sourcePath: input.path,
          inputPath: input.path,
          probe: (_) async {
            await input.delete();
            return null;
          },
        ),
        throwsFormatException,
      );
      await input.writeAsBytes([1]);
      var cancelled = false;
      await expectLater(
        PluginFileContext.forExecution(
          sourcePath: input.path,
          inputPath: input.path,
          checkActive: () {
            if (cancelled) throw StateError('cancelled');
          },
          probe: (_) async {
            cancelled = true;
            return null;
          },
        ),
        throwsStateError,
      );
    },
  );

  test(
    'native probe reports transformed current input separately from source',
    () async {
      final library = Platform.environment['FFMPEGPP_TEST_LIBRARY']!;
      final ffmpeg = Platform.environment['FFMPEGPP_MEDIA_TEST_FFMPEG']!;
      final ffprobe = Platform.environment['FFMPEGPP_MEDIA_TEST_FFPROBE']!;
      final directory = await Directory.systemTemp.createTemp(
        'fpp-context-native-',
      );
      final process = NativeProcessManager();
      final backend = BackendClient(process);
      final source = '${directory.path}/source.mp4';
      final input = '${directory.path}/current.wav';
      try {
        final generated = await Process.run(ffmpeg, [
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
          'mpeg4',
          '-c:a',
          'aac',
          source,
        ]);
        expect(generated.exitCode, 0, reason: '${generated.stderr}');
        final transformed = await Process.run(ffmpeg, [
          '-hide_banner',
          '-loglevel',
          'error',
          '-y',
          '-i',
          source,
          '-t',
          '0.25',
          '-vn',
          '-c:a',
          'pcm_s16le',
          input,
        ]);
        expect(transformed.exitCode, 0, reason: '${transformed.stderr}');
        await process.start(library);
        expect((await process.waitForReady())['type'], 'ready');
        await backend.setPaths(
          ffmpeg: ffmpeg,
          ffprobe: ffprobe,
          tempDir: directory.path,
        );
        final context = (await PluginFileContext.forExecution(
          sourcePath: source,
          inputPath: input,
          probe: (path) => backend.probeForTask('file-context-native', path),
        )).toJson();
        expect(context['source']['media_type'], 'video');
        expect(context['source']['width'], 160);
        expect(context['source']['height'], 96);
        expect(context['source']['duration_seconds'], closeTo(1, 0.1));
        expect(context['input']['media_type'], 'audio');
        expect(context['input']['width'], isNull);
        expect(context['input']['duration_seconds'], closeTo(0.25, 0.01));
        expect(context['input']['audio_codec'], 'pcm_s16le');
        expect(context['source']['size_bytes'], await File(source).length());
        expect(context['input']['size_bytes'], await File(input).length());
        expect(context.toString(), isNot(contains(directory.path)));
        // Keep actual bytes and probe measurements in test evidence.
        // ignore: avoid_print
        print('Native file_context measured: $context');
      } finally {
        await process.shutdown();
        backend.dispose();
        process.dispose();
        await directory.delete(recursive: true);
      }
    },
    skip:
        Platform.environment['FFMPEGPP_TEST_LIBRARY'] == null ||
            Platform.environment['FFMPEGPP_MEDIA_TEST_FFMPEG'] == null ||
            Platform.environment['FFMPEGPP_MEDIA_TEST_FFPROBE'] == null
        ? 'Set explicit native library and FFmpeg/FFprobe paths for real probe.'
        : false,
  );
}
