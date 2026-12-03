import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/task_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _inputPath =
    '/media/archive/long-project-name/source-files/very-long-input-file-name-for-responsive-layout-check.mkv';
const _outputPath =
    '/media/archive/long-project-name/finished-files/very-long-output-file-name-for-responsive-layout-check.mp4';

TaskInfo _completedTask() => TaskInfo(
  id: 'layout-completed-task',
  videoId: 'layout-video',
  filename: 'responsive-layout-check.mkv',
  inputPath: _inputPath,
  outputPath: _outputPath,
  config: TranscodeConfig(),
  status: TaskStatus.completed,
  progress: 100,
  fps: '30 fps',
  bitrate: '4.2 Mb/s',
  frame: 1800,
  outputSize: 5600000,
  pipelineCalls: [
    BackendCall(action: 'transcode', params: const {'codec': 'h264'}),
    BackendCall(action: 'metadata_strip', params: const {}),
  ],
  callProgresses: const [1, 1],
  command: const ['ffmpeg', '-i', _inputPath, _outputPath],
  logLines: const ['Finished successfully'],
);

Future<void> _mount(
  WidgetTester tester,
  AppState state, {
  required bool mobile,
  required double width,
  required double height,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width - 32,
                child: TaskDetails(task: _completedTask(), mobile: mobile),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late AppState state;

  setUp(() {
    state = AppState()..config.language = 'en';
  });
  tearDown(() => state.dispose());

  testWidgets('wide desktop pairs file information with technical stats', (
    tester,
  ) async {
    await _mount(tester, state, mobile: false, width: 1280, height: 1000);

    expect(find.text('Input'), findsOneWidget);
    expect(find.text('Output'), findsOneWidget);
    expect(find.text(_inputPath), findsOneWidget);
    expect(find.text(_outputPath), findsOneWidget);
    expect(find.text('30 fps'), findsOneWidget);
    expect(find.byTooltip('Open Folder'), findsNWidgets(2));
    expect(find.byTooltip('Open File'), findsOneWidget);

    final fileSection = tester.getRect(
      find.byKey(const ValueKey('task-file-info-section')),
    );
    final statsSection = tester.getRect(
      find.byKey(const ValueKey('task-tech-stats-section')),
    );
    expect((fileSection.top - statsSection.top).abs(), lessThan(1));
    expect(fileSection.right, lessThan(statsSection.left));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'narrow mobile keeps paths reachable and switches detail sections',
    (tester) async {
      await _mount(tester, state, mobile: true, width: 360, height: 800);

      expect(find.text('Input'), findsOneWidget);
      expect(find.text('Output'), findsOneWidget);
      expect(find.byType(RunningNodeViewport), findsNothing);
      expect(find.text(_inputPath), findsOneWidget);
      expect(find.text(_outputPath), findsOneWidget);
      expect(find.text('30 fps'), findsNothing);
      expect(find.byTooltip('Open Folder'), findsNWidgets(2));
      expect(find.byTooltip('Open File'), findsOneWidget);
      expect(find.byType(SelectionArea), findsOneWidget);

      final inputPathText = tester.widget<Text>(find.text(_inputPath));
      expect(inputPathText.softWrap, isNot(false));
      expect(inputPathText.maxLines, 2);
      expect(tester.getSize(find.text(_inputPath)).height, greaterThan(20));
      await tester.ensureVisible(find.byTooltip('Open File'));

      final pipelineTab = find.widgetWithText(
        ChoiceChip,
        'Processing Pipeline',
      );
      await tester.ensureVisible(pipelineTab);
      await tester.tap(pipelineTab);
      await tester.pumpAndSettle();
      expect(find.text('Pending'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final statsTab = find.widgetWithText(ChoiceChip, 'Technical Stats');
      await tester.ensureVisible(statsTab);
      await tester.tap(statsTab);
      await tester.pumpAndSettle();
      expect(find.text('30 fps'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
