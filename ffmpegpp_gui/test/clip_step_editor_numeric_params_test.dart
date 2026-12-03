import 'dart:convert';

import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/clip_step_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('clip preview accepts integer time values from imported JSON', (
    tester,
  ) async {
    final state = AppState();
    final params =
        jsonDecode('{"start_time":1,"end_time":3}') as Map<String, dynamic>;
    addTearDown(state.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: ClipStepEditor(
              params: params,
              onChanged: () {},
              videoPath: '/missing/clip-integer-params.mp4',
              videoDuration: 10,
              isZh: false,
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    await tester.pump();

    final fields = tester
        .widgetList<TextField>(find.byType(TextField))
        .toList();
    expect(fields[0].controller!.text, '00:00:01.000');
    expect(fields[1].controller!.text, '00:00:03.000');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
