import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/audio/audio_preview_session.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/extract_audio_step_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'audio/preview_fakes.dart';

class _PreviewPlayer extends Fake implements AudioPlayer {
  late final states = StreamController<PlayerState>.broadcast();
  late final playback = Completer<void>();
  late final loading = Completer<void>();
  bool holdLoad = false;
  int playCalls = 0;
  int disposals = 0;

  @override
  Stream<PlayerState> get playerStateStream => states.stream;

  @override
  Stream<PlayerException> get errorStream => const Stream.empty();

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

  setUp(() {
    player = _PreviewPlayer();
    directory = Directory.systemTemp.createTempSync('fpp_audio_lifecycle_');
    videoPath = '${directory.path}/source.mp4';
    File(videoPath).writeAsBytesSync([0]);
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  Future<void> pumpEditor(WidgetTester tester, {bool preview = true}) async {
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
              createPreviewSession: () => AudioPreviewSession(
                createPlayer: () => player,
                createProcess: PreviewProcessFake.new,
                resolveFfmpeg: () => 'unused-test-ffmpeg',
              ),
            ),
          ),
        ),
      ),
    );
    if (preview) {
      await tester.tap(find.byTooltip('Preview'));
      await tester.pump();
    }
  }

  testWidgets('preview exposes stop until playback completes', (tester) async {
    await pumpEditor(tester);
    expect(player.playCalls, 1);
    expect(find.byTooltip('Stop'), findsOneWidget);
    player.finish();
    await tester.pump();
    expect(find.byTooltip('Preview'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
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
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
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
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    expect(player.disposals, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'closed text input callback releases editor and ignores late input',
    (tester) async {
      await pumpEditor(tester, preview: false);
      final editor = tester.widget<ExtractAudioStepEditor>(
        find.byType(ExtractAudioStepEditor),
      );
      final field = tester.widget<TextFormField>(
        find.byType(TextFormField).first,
      );
      final retainedCallback = field.onChanged!;
      await tester.tap(find.byType(TextFormField).first);
      await tester.enterText(find.byType(TextFormField).first, '1');
      await tester.pump();
      final valueBeforeRemoval = editor.params['start_time'];
      await tester.pumpWidget(const SizedBox.shrink());
      retainedCallback('2');
      expect(editor.params['start_time'], valueBeforeRemoval);
      expect(tester.testTextInput.hasAnyClients, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
