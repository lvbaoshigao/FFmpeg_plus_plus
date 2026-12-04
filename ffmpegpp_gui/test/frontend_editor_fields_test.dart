import 'package:ffmpegpp_gui/widgets/step_editors/audio_quality_step_editor.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/av_process_step_editor.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/image_to_video_step_editor.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/output_step_editor.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/speed_step_editor.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:provider/provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

typedef _Editor = Widget Function(Map<String, dynamic>, VoidCallback);

Future<void> _exercise(
  WidgetTester tester, {
  required Map<String, dynamic> initial,
  required Map<String, dynamic> updated,
  required _Editor editor,
  required Map<String, String> expected,
}) async {
  tester.view.physicalSize = const Size(1200, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  var params = initial;
  late StateSetter rebuild;
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>(
      create: (_) => AppState(),
      child: MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) {
              rebuild = setState;
              return SingleChildScrollView(
                child: editor(params, () => setState(() {})),
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  Finder field(String label) => find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label,
  );
  void check() {
    for (final entry in expected.entries) {
      expect(
        tester.widget<TextField>(field(entry.key)).controller!.text,
        entry.value,
      );
    }
  }

  // Undo replaces the map while retaining the selected node's key.
  rebuild(() => params = {...params, ...updated});
  await tester.pumpAndSettle();
  check();
  // A no-op parent rebuild must preserve selection and incomplete user drafts.
  final controller = tester
      .widget<TextField>(field(expected.keys.first))
      .controller!;
  controller.value = controller.value.copyWith(
    selection: const TextSelection.collapsed(offset: 1),
  );
  final selection = controller.selection;
  rebuild(() {});
  await tester.pump();
  expect(controller.selection, selection);
  // AI/MCP mutate the selected map in place, without replacing the widget key.
  rebuild(() => params.addAll(initial));
  await tester.pumpAndSettle();
  rebuild(() => params.addAll(updated));
  await tester.pumpAndSettle();
  check();
  await tester.ensureVisible(field(expected.keys.first));
  await tester.enterText(field(expected.keys.first), '12');
  await tester.pumpAndSettle();
  expect(controller.text, '12');
  controller.selection = const TextSelection.collapsed(offset: 1);
  rebuild(() {});
  await tester.pump();
  expect(controller.text, '12');
  expect(controller.selection.baseOffset, 1);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets(
    'output fields follow undo and AI edits without resetting same values',
    (tester) async {
      await _exercise(
        tester,
        initial: {
          'naming_mode': 'custom',
          'naming_value': 'old.mp4',
          'output_dir': '/old',
        },
        updated: {'naming_value': 'new.mp4', 'output_dir': '/new'},
        expected: {
          'Filename': 'new.mp4',
          'Output dir (empty=follow settings)': '/new',
        },
        editor: (params, changed) => OutputStepEditor(
          key: const ValueKey('node'),
          params: params,
          onChanged: changed,
          sourceFilename: 'source.mp4',
          isZh: false,
        ),
      );
    },
  );
  testWidgets(
    'AV fields follow undo and AI edits without resetting same values',
    (tester) async {
      await _exercise(
        tester,
        initial: {
          'rate_mode': 'bitrate',
          'video_bitrate': 1000,
          'resolution': 'custom',
          'resolution_w': 640,
          'resolution_h': 360,
          'fps': 'custom',
          'fps_value': 24.0,
          'audio_bitrate_mode': 'custom',
          'audio_bitrate': 128,
        },
        updated: {
          'video_bitrate': 2000,
          'resolution_w': 1280,
          'resolution_h': 720,
          'fps_value': 30.0,
          'audio_bitrate': 192,
        },
        expected: {
          'Bitrate (kbps)': '2000',
          'W': '1280',
          'H': '720',
          'Custom FPS': '30.0',
          'Custom Bitrate (kbps)': '192',
        },
        editor: (params, changed) => AvProcessStepEditor(
          key: const ValueKey('node'),
          params: params,
          onChanged: changed,
          isZh: false,
        ),
      );
    },
  );
  testWidgets('audio bitrate field follows undo and AI edits', (tester) async {
    await _exercise(
      tester,
      initial: {'bitrate_mode': 'custom', 'audio_bitrate': 128},
      updated: {'audio_bitrate': 256},
      expected: {'Custom Bitrate (kbps)': '256'},
      editor: (params, changed) => AudioQualityStepEditor(
        key: const ValueKey('node'),
        params: params,
        onChanged: changed,
        isZh: false,
      ),
    );
  });
  testWidgets('image order field follows undo and AI edits', (tester) async {
    await _exercise(
      tester,
      initial: {'order_mode': 'manual', 'manual_order': '1,2,3'},
      updated: {'manual_order': '3,2,1'},
      expected: {'Enter index order': '3,2,1'},
      editor: (params, changed) => ImageToVideoStepEditor(
        key: const ValueKey('node'),
        params: params,
        onChanged: changed,
        containerFileCount: 3,
        isZh: false,
      ),
    );
  });
  testWidgets('custom speed field follows undo and AI edits', (tester) async {
    await _exercise(
      tester,
      initial: {'custom_speed': true, 'custom_speed_value': 5.0},
      updated: {'custom_speed_value': 20.0},
      expected: {'Speed Value': '20.0'},
      editor: (params, changed) => SpeedStepEditor(
        key: const ValueKey('node'),
        params: params,
        onChanged: changed,
        isZh: false,
      ),
    );
  });
}
