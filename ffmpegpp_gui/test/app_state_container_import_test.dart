import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';

void main() {
  test('folder import includes supported M2TS files in its container', () async {
    final state = AppState();
    addTearDown(state.dispose);
    final directory = await Directory.systemTemp.createTemp(
      'ffmpegpp-container-import-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final filepath =
        '${directory.path}${Platform.pathSeparator}sample.m2ts';
    await File(filepath).writeAsBytes(const [0]);

    await state.addContainerFromFolder(directory.path);

    expect(state.videos.map((video) => video.filepath), contains(filepath));
    expect(state.containers, hasLength(1));
    expect(state.containers.single.items, hasLength(1));
    expect(
      state.containers.single.items.single.fileId,
      state.videos.single.id,
    );
  });
}
