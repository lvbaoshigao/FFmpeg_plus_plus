import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/extract_audio_step_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

class _PreviewPlayer extends Fake implements AudioPlayer {
  final states = StreamController<PlayerState>.broadcast();
  final playback = Completer<void>();
  final loading = Completer<void>();
  bool holdLoad = false;
  int playCalls = 0;
  int disposals = 0;

  @override
  Stream<PlayerState> get playerStateStream => states.stream;

  @override
  Future<Duration?> setFilePath(
    String filePath, {
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) async {
    if (holdLoad) await loading.future;
    return const Duration(seconds: 10);
  }

  @override
  Future<void> play() {
    playCalls++;
    states.add(PlayerState(true, ProcessingState.ready));
    return playback.future;
  }

  void finish() {
    states.add(PlayerState(true, ProcessingState.completed));
    if (!playback.isCompleted) playback.complete();
  }

  @override
  Future<void> stop() async {
    if (!playback.isCompleted) playback.complete();
  }

  @override
  Future<void> dispose() async {
    disposals++;
    if (!playback.isCompleted) playback.complete();
    await states.close();
  }
}

void main() {
  late _PreviewPlayer player;
  late Directory directory;
  late String videoPath;
  late File preview;

  setUp(() {
    player = _PreviewPlayer();
    directory = Directory.systemTemp.createTempSync('fpp_audio_lifecycle_');
    videoPath = '${directory.path}/source.mp4';
    final hash = '${videoPath.hashCode}_0_100';
    preview = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}ffmpegpp_audio_preview_$hash.m4a',
    )..writeAsBytesSync([0]);
  });

  tearDown(() async {
    await preview.delete();
    await directory.delete(recursive: true);
  });

  Future<void> pumpEditor(WidgetTester tester) async {
    final params = <String, dynamic>{'extract_mode': 'clip'};
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>(
        create: (_) => AppState(),
        child: MaterialApp(
          home: Scaffold(
            body: ExtractAudioStepEditor(
              params: params,
              onChanged: () {},
              videoPath: videoPath,
              videoDuration: 10,
              isZh: false,
              createPlayer: () => player,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Preview'));
    await tester.pump();
  }

  testWidgets('preview exposes stop until playback completes', (tester) async {
    await pumpEditor(tester);
    expect(player.playCalls, 1);
    expect(find.byTooltip('Stop'), findsOneWidget);
    player.finish();
    await tester.pump();
    expect(find.byTooltip('Preview'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(player.disposals, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing during load releases player without starting playback', (
    tester,
  ) async {
    player.holdLoad = true;
    await pumpEditor(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    player.loading.complete();
    await tester.pump();
    expect(player.playCalls, 0);
    expect(player.disposals, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing to full extraction cancels pending preview playback', (
    tester,
  ) async {
    player.holdLoad = true;
    await pumpEditor(tester);
    await tester.tap(find.text('Full'));
    await tester.pump();
    player.loading.complete();
    await tester.pump();
    expect(player.playCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(player.disposals, 1);
    expect(tester.takeException(), isNull);
  });
}
