// Real Linux editor lifecycle probe. Inspect getAllocationProfile(gc:true)
// after AUDIO_EDITOR_READY_FOR_GC. Uses the real player and extraction process.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/audio/audio_preview_backend.dart';
import 'package:ffmpegpp_gui/services/audio/audio_preview_session.dart';
import 'package:ffmpegpp_gui/services/preview/bounded_preview_process.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/extract_audio_step_editor.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ChangeNotifierProvider(
      create: (_) => AppState(),
      child: const MaterialApp(home: _EditorProbe()),
    ),
  );
}

class _EditorProbe extends StatefulWidget {
  const _EditorProbe();
  @override
  State<_EditorProbe> createState() => _EditorProbeState();
}

class _EditorProbeState extends State<_EditorProbe> {
  final _editorKey = GlobalKey();
  final _weakEditors = <WeakReference<Object>>[];
  String? _input;
  AudioPreviewSession? _session;
  AudioPlayer? _player;
  final _cycles = <Map<String, Object?>>[];
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run()));
  }

  AudioPreviewSession _makeSession() => _session = AudioPreviewSession(
    createPlayer: () => _player = AudioPreviewBackend.createPlayer(),
  );

  List<T> _widgets<T extends Widget>() {
    final result = <T>[];
    void visit(Element element) {
      if (element.widget is T) result.add(element.widget as T);
      element.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return result;
  }

  Future<void> _cycle(String input, {required bool shouldPlay}) async {
    setState(() => _input = input);
    await WidgetsBinding.instance.endOfFrame;
    _weakEditors.add(WeakReference(_editorKey.currentState!));
    final field = _widgets<TextFormField>().first;
    _widgets<EditableText>().first.focusNode.requestFocus();
    await WidgetsBinding.instance.endOfFrame;
    field.onChanged!('0');
    await WidgetsBinding.instance.endOfFrame;
    _widgets<IconButton>()
        .firstWhere((button) => button.tooltip == 'Preview')
        .onPressed!();
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (_session!.isExtracting && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    int? position;
    if (shouldPlay) {
      if (_session!.error != null || !_session!.isPlaying) {
        throw StateError(_session!.error ?? 'not playing');
      }
      position =
          (await _player!.positionStream
                  .firstWhere(
                    (value) => value >= const Duration(milliseconds: 250),
                  )
                  .timeout(const Duration(seconds: 10)))
              .inMilliseconds;
    } else if (_session!.error == null) {
      throw StateError('Expected extraction failure');
    }
    _cycles.add({'played': shouldPlay, 'position_ms': position});
    final session = _session!;
    setState(() => _input = null);
    await WidgetsBinding.instance.endOfFrame;
    await session.close().timeout(const Duration(seconds: 10));
    _session = null;
    _player = null;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  Future<void> _run() async {
    final directory = Directory.systemTemp.createTempSync('fpp_editor_smoke_');
    try {
      final input = File('${directory.path}/tone.m4a');
      final badInput = File('${directory.path}/invalid.m4a')
        ..writeAsStringSync('invalid');
      final generation = await BoundedPreviewProcess().run('/usr/bin/ffmpeg', [
        '-nostdin',
        '-hide_banner',
        '-loglevel',
        'error',
        '-y',
        '-f',
        'lavfi',
        '-i',
        'sine=frequency=440:sample_rate=48000',
        '-t',
        '4',
        '-c:a',
        'aac',
        input.path,
      ]);
      if (!generation.succeeded) throw StateError('fixture failed');
      await _cycle(input.path, shouldPlay: true);
      await _cycle(badInput.path, shouldPlay: false);
      await _cycle(input.path, shouldPlay: true);
      directory.deleteSync(recursive: true);
      setState(() => _ready = true);
      await WidgetsBinding.instance.endOfFrame;
      stdout.writeln('AUDIO_EDITOR_READY_FOR_GC ${jsonEncode(_cycles)}');
    } catch (error, stack) {
      stderr.writeln('AUDIO_EDITOR_FAILED: $error\n$stack');
      exit(1);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: _input == null
        ? Center(
            child: Text(_ready ? 'AUDIO_EDITOR_READY_FOR_GC' : 'Preparing'),
          )
        : ExtractAudioStepEditor(
            key: _editorKey,
            params: Map<String, dynamic>.of(const {
              'extract_mode': 'clip',
              'start_time': 0.0,
              'end_time': 4.0,
            }),
            onChanged: () {},
            videoPath: _input!,
            videoDuration: 4,
            isZh: false,
            createPreviewSession: _makeSession,
          ),
  );
}
