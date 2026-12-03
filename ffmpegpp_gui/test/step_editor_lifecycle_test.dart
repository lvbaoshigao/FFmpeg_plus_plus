import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/app_slider.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/audio_volume_step_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('removing an editor cancels its pending page commit', (
    tester,
  ) async {
    final params = <String, dynamic>{};
    var commits = 0;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>(
        create: (_) => AppState(),
        child: MaterialApp(
          home: Scaffold(
            body: AudioVolumeStepEditor(
              params: params,
              onChanged: () => commits++,
            ),
          ),
        ),
      ),
    );

    final slider = tester.widget<AppSlider>(find.byType(AppSlider).first);
    slider.onChanged!(0.5);
    slider.onChanged!(0.6);
    expect(commits, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    // End without advancing the clock: the removed editor must leave no timer.
    expect(tester.takeException(), isNull);
  });
}
