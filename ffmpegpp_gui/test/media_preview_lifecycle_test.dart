import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/app_slider.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/clip_step_editor.dart';
import 'package:ffmpegpp_gui/widgets/step_editors/frame_step_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

void main() {
  for (final frame in [false, true]) {
    group(frame ? 'frame preview' : 'clip preview', () {
      late List<Completer<String?>> previews;
      late List<double> times;
      late Map<String, dynamic> params;
      final oldPath = File('rele/icon.png').absolute.path;
      final newPath = File('rele/wx.png').absolute.path;

      setUp(() {
        previews = [];
        times = [];
        params = {};
      });

      Future<String?> generate(String path, double time, {int width = 480}) {
        times.add(time);
        final result = Completer<String?>();
        previews.add(result);
        return result.future;
      }

      Future<void> pumpEditor(WidgetTester tester) async {
        tester.view.physicalSize = const Size(1000, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ChangeNotifierProvider<AppState>(
            create: (_) => AppState(),
            child: MaterialApp(
              home: Scaffold(
                body: frame
                    ? FrameStepEditor(
                        params: params,
                        onChanged: () {},
                        videoPath: 'input.mp4',
                        videoDuration: 10,
                        isZh: false,
                        generatePreview: generate,
                      )
                    : ClipStepEditor(
                        params: params,
                        onChanged: () {},
                        videoPath: 'input.mp4',
                        videoDuration: 10,
                        isZh: false,
                        generatePreview: generate,
                      ),
              ),
            ),
          ),
        );
        final context = tester.element(find.byType(Scaffold));
        await tester.runAsync(() async {
          for (final path in [oldPath, newPath]) {
            await precacheImage(
              ResizeImage(FileImage(File(path)), width: frame ? 1440 : 960),
              context,
            );
          }
        });
      }

      void changeTime(WidgetTester tester, double time) {
        if (frame) {
          tester.widget<AppSlider>(find.byType(AppSlider)).onChanged!(time);
        } else {
          tester.widget<AppRangeSlider>(find.byType(AppRangeSlider)).onChanged!(
            RangeValues(time, 10),
          );
        }
      }

      String imagePath(WidgetTester tester) {
        final image = tester.widget<Image>(find.byType(Image));
        return ((image.image as ResizeImage).imageProvider as FileImage)
            .file
            .path;
      }

      testWidgets('late old request cannot replace the latest frame', (
        tester,
      ) async {
        await pumpEditor(tester);
        changeTime(tester, 2);
        await tester.pump(const Duration(milliseconds: 300));
        expect(times, [0, 2]);
        previews[1].complete(newPath);
        await tester.pumpAndSettle();
        expect(imagePath(tester), newPath);
        previews[0].complete(oldPath);
        await tester.pump();
        expect(imagePath(tester), newPath);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      });

      testWidgets('editing invalidates old work before debounce expires', (
        tester,
      ) async {
        await pumpEditor(tester);
        changeTime(tester, 2);
        previews[0].complete(oldPath);
        await tester.pump();
        expect(find.byType(Image), findsNothing);
        if (frame) {
          expect(find.byType(AppCircularProgressIndicator), findsOneWidget);
        }
        await tester.pump(const Duration(milliseconds: 300));
        previews[1].complete(newPath);
        await tester.pumpAndSettle();
        expect(imagePath(tester), newPath);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      });

      testWidgets('failed extraction clears loading and permits retry', (
        tester,
      ) async {
        await pumpEditor(tester);
        previews[0].completeError(StateError('preview failed'));
        await tester.pump();
        expect(find.byType(AppCircularProgressIndicator), findsNothing);
        expect(tester.takeException(), isNull);
        changeTime(tester, 2);
        await tester.pump(const Duration(milliseconds: 300));
        previews[1].complete(newPath);
        await tester.pumpAndSettle();
        expect(imagePath(tester), newPath);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    });
  }
}
