// Real FFI + guest + analysis + final AppState publication. Run explicitly:
// PLUGIN_TEST_LIBRARY=/absolute/libffmpegpp.so \
// PLUGIN_TEST_PACKAGES=/absolute/sdk-packages \
// flutter test --no-pub test/plugin_native_analysis_test.dart
// The package directory contains loudness-normalize.fppplugin,
// silence-trim.fppplugin and auto-crop.fppplugin built from the SDK examples.
// Optional PLUGIN_TEST_FFMPEG / PLUGIN_TEST_FFPROBE select actual tools.
// No synthetic fallback, binary fixture, or implicit library search is used.
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/plugins/plugin_execution.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_node_catalog.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/backend_client.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:ffmpegpp_gui/services/task_process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ProcessResult> tool(String executable, List<String> args) async {
  final result = await Process.run(executable, args);
  expect(result.exitCode, 0, reason: '$executable failed: ${result.stderr}');
  return result;
}

Future<Map<String, dynamic>> probe(String executable, String path) async {
  final result = await tool(executable, [
    '-v',
    'error',
    '-show_streams',
    '-show_format',
    '-of',
    'json',
    path,
  ]);
  return jsonDecode(result.stdout as String) as Map<String, dynamic>;
}

double duration(Map<String, dynamic> value) =>
    double.parse(value['format']['duration'] as String);
Map<String, dynamic> measurement(ProcessResult result) {
  final log = result.stderr as String;
  final start = log.lastIndexOf('{');
  expect(start, greaterThanOrEqualTo(0));
  return jsonDecode(log.substring(start, log.indexOf('}', start) + 1))
      as Map<String, dynamic>;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final library = Platform.environment['PLUGIN_TEST_LIBRARY'];
  test(
    'real SDK analysis guests produce verified media through AppState staging',
    () async {
      expect(library, isNotEmpty);
      final packages = Platform.environment['PLUGIN_TEST_PACKAGES'];
      expect(
        packages,
        isNotNull,
        reason: 'Set PLUGIN_TEST_PACKAGES to the directory of three built SDK packages.',
      );
      final ffmpeg = Platform.environment['PLUGIN_TEST_FFMPEG'] ?? 'ffmpeg';
      final ffprobe = Platform.environment['PLUGIN_TEST_FFPROBE'] ?? 'ffprobe';
      final root = await Directory.systemTemp.createTemp(
        'fpp-native-analysis-',
      );
      addTearDown(() => root.delete(recursive: true));
      final process = NativeProcessManager();
      addTearDown(process.dispose);
      await process.start(library!);
      expect((await process.waitForReady())['type'], 'ready');
      final backend = BackendClient(process);
      await backend.setPaths(ffmpeg: ffmpeg, ffprobe: ffprobe);
      final discovered = await backend.pluginCapabilities();
      final capabilities = PluginExecutionCapabilities.fromBackendResponse(
        discovered,
      );
      expect(
        capabilities.analysis?.analyzers,
        containsAll(['loudness', 'silence', 'crop']),
      );
      expect(capabilities.supportsFfmpeg, isTrue);
      final pluginRoot = Directory('${root.path}/plugins')..createSync();
      expect(
        (await backend.configurePluginRoot(pluginRoot.path))['success'],
        isTrue,
      );
      final executions = <Map<String, dynamic>>[];
      final operations = <Map<String, dynamic>>[];
      final manager = PluginManager(
        root: pluginRoot,
        appVersion: '6.0.0-beta3',
        catalog: PluginNodeCatalog(),
        runtime: NativePluginRuntime((module, entry, request, limits, {taskId}) async {
          final reply = await backend.invokePlugin(
            modulePath: module,
            entry: entry,
            request: request,
            limits: limits.toJson(),
            taskId: taskId,
            timeoutSeconds:
                (nativePluginTransportTimeout(limits).inMilliseconds + 999) ~/
                1000,
          );
          if (entry == 'Node_execute') {
            executions.add(
              jsonDecode(jsonEncode(request)) as Map<String, dynamic>,
            );
            if (reply['success'] == true && reply['data'] is Map) {
              final data = Map<String, dynamic>.from(reply['data'] as Map);
              if (data.containsKey('operation')) operations.add(data);
            }
          }
          return reply;
        }),
      );
      manager.setExecutionCapabilities(capabilities);
      await manager.initialize();
      await manager.setFeatureEnabled(true);
      final state = AppState.forPluginTest(
        manager: manager,
        backend: backend,
        capabilities: capabilities,
      );
      addTearDown(state.dispose);
      state.config
        ..pluginsEnabled = true
        ..fluidCloudProgress = false
        ..islandProgress = false;
      for (final name in ['loudness-normalize', 'silence-trim', 'auto-crop']) {
        final installed = await manager.installPackage(
          await File('${packages!}/$name.fppplugin').readAsBytes(),
        );
        await manager.setEnabled(
          installed.manifest.id,
          true,
          previewAcknowledged: true,
        );
      }
      final loudness = '${root.path}/loudness.wav';
      final edges = '${root.path}/edges.wav';
      final padded = '${root.path}/padded.mkv';
      final black = '${root.path}/black.mkv';
      final silent = '${root.path}/silent.wav';
      await tool(ffmpeg, [
        '-v',
        'error',
        '-y',
        '-f',
        'lavfi',
        '-i',
        r'aevalsrc=if(lt(t\,4)\,0.03\,0.10)*sin(2*PI*1000*t):s=48000:d=8',
        '-c:a',
        'pcm_s16le',
        loudness,
      ]);
      await tool(ffmpeg, [
        '-v',
        'error',
        '-y',
        '-f',
        'lavfi',
        '-i',
        r'aevalsrc=if(between(t\,1\,3)+between(t\,4\,6)\,0.1*sin(2*PI*1000*t)\,0):s=48000:d=7',
        '-c:a',
        'pcm_s16le',
        edges,
      ]);
      await tool(ffmpeg, [
        '-v',
        'error',
        '-y',
        '-f',
        'lavfi',
        '-i',
        'color=black:s=320x240:r=25:d=4',
        '-vf',
        'drawbox=x=32:y=40:w=256:h=160:color=white:t=fill',
        '-c:v',
        'ffv1',
        padded,
      ]);
      await tool(ffmpeg, [
        '-v',
        'error',
        '-y',
        '-f',
        'lavfi',
        '-i',
        'color=black:s=320x240:r=25:d=4',
        '-c:v',
        'ffv1',
        black,
      ]);
      await tool(ffmpeg, [
        '-v',
        'error',
        '-y',
        '-f',
        'lavfi',
        '-i',
        'anullsrc=r=48000:cl=mono',
        '-t',
        '4',
        '-c:a',
        'pcm_s16le',
        silent,
      ]);
      var task = 0;
      Future<(Map<String, dynamic>, String)> run(
        String name,
        String input,
        String type,
      ) async {
        final installed = manager.plugin('org.ffmpegpp.examples.$name')!;
        final node = installed.manifest.nodes.single;
        final output =
            '${root.path}/result-${++task}${type == 'video' ? '.mkv' : '.wav'}';
        final result = await state.runPluginCallForTest(
          TaskProcessRunner().createRun(),
          'native-analysis-$task',
          {
            'input': input,
            'output': output,
            'media_type': type,
            'input_media_type': type,
            'output_media_type': type,
            'plugin': {
              'id': installed.manifest.id,
              'node': node.id,
              'version': installed.manifest.version,
              'schema_version': node.schemaVersion,
            },
            'values': <String, dynamic>{},
          },
        );
        return (result, output);
      }

      final normalized = await run('loudness-normalize', loudness, 'audio');
      expect(
        normalized.$1['success'],
        isTrue,
        reason: normalized.$1.toString(),
      );
      final firstPass =
          executions.last['host_response']['result']['data'] as Map;
      final independent = measurement(
        await tool(ffmpeg, [
          '-hide_banner',
          '-i',
          loudness,
          '-af',
          'asetpts=PTS-STARTPTS,loudnorm=I=-16:TP=-1.5:LRA=7:print_format=json',
          '-f',
          'null',
          '-',
        ]),
      );
      for (final pair in {
        'input_i': 'input_i',
        'input_tp': 'input_tp',
        'input_lra': 'input_lra',
        'input_thresh': 'input_thresh',
        'target_offset': 'target_offset',
      }.entries) {
        expect(
          (firstPass[pair.key] as num).toDouble(),
          closeTo(double.parse(independent[pair.value] as String), 0.05),
        );
      }
      final normalizedMeasurement = measurement(
        await tool(ffmpeg, [
          '-hide_banner',
          '-i',
          normalized.$2,
          '-af',
          'loudnorm=I=-16:TP=-1.5:LRA=7:print_format=json',
          '-f',
          'null',
          '-',
        ]),
      );
      expect(
        double.parse(normalizedMeasurement['input_i'] as String),
        closeTo(-16, 0.5),
      );
      expect(
        double.parse(normalizedMeasurement['input_tp'] as String),
        lessThanOrEqualTo(-1.3),
      );
      expect(
        (operations.last['arguments'] as List).join(' '),
        contains('measured_I='),
      );
      final trimmed = await run('silence-trim', edges, 'audio');
      expect(trimmed.$1['success'], isTrue, reason: trimmed.$1.toString());
      expect(duration(await probe(ffprobe, trimmed.$2)), closeTo(5, 0.02));
      final trim = executions.last['host_response']['result']['data'];
      expect(trim['trim_start_seconds'], closeTo(1, 0.02));
      expect(trim['trim_end_seconds'], closeTo(6, 0.02));
      final internalPause = await tool(ffmpeg, [
        '-hide_banner',
        '-i',
        trimmed.$2,
        '-af',
        'silencedetect=n=-45dB:d=0.25',
        '-f',
        'null',
        '-',
      ]);
      final pauseLog = internalPause.stderr as String;
      final pauseStart = RegExp(r'silence_start: ([0-9.]+)').firstMatch(pauseLog);
      final pauseEnd = RegExp(r'silence_end: ([0-9.]+)').firstMatch(pauseLog);
      expect(pauseStart, isNotNull);
      expect(pauseEnd, isNotNull);
      expect(double.parse(pauseStart![1]!), closeTo(2, 0.02));
      expect(double.parse(pauseEnd![1]!), closeTo(3, 0.02));
      final cropped = await run('auto-crop', padded, 'video');
      expect(cropped.$1['success'], isTrue, reason: cropped.$1.toString());
      final video = await probe(ffprobe, cropped.$2);
      final stream = (video['streams'] as List).firstWhere(
        (s) => s['codec_type'] == 'video',
      );
      expect(stream['width'], 256);
      expect(stream['height'], 160);
      expect(duration(video), closeTo(4, 0.04));
      final fallback = await run('auto-crop', black, 'video');
      expect(fallback.$1['success'], isTrue, reason: fallback.$1.toString());
      expect(
        await File(fallback.$2).readAsBytes(),
        await File(black).readAsBytes(),
      );
      final failed = await run('silence-trim', silent, 'audio');
      expect(failed.$1['success'], isFalse);
      expect(File(failed.$2).existsSync(), isFalse);
      expect(
        root.listSync().whereType<Directory>().where(
          (d) => d.path.contains('.ffmpegpp-plugin-'),
        ),
        isEmpty,
      );
      expect(
        executions.where((r) => r.containsKey('host_response')),
        hasLength(5),
      );
    },
    skip: library == null || library.isEmpty
        ? 'Set PLUGIN_TEST_LIBRARY and PLUGIN_TEST_PACKAGES to run real FFI/SDK/media acceptance; no native artifacts are bundled.'
        : false,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
