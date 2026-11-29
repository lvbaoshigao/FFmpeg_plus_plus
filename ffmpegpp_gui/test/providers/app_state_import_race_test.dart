import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'concurrent container appends retain both batches and unique indexes',
    () async {
      final state = AppState();
      addTearDown(state.dispose);
      state.addEmptyContainer('media');
      final id = state.containers.single.id;
      await Future.wait([
        state.addFilesToContainer(id, ['first.mp4', 'second.mp4']),
        state.addFilesToContainer(id, ['third.mp4', 'fourth.mp4']),
      ]);
      final items = state.containers.single.items;
      expect(items, hasLength(4));
      expect(items.map((item) => item.index), [1, 2, 3, 4]);
      expect(items.map((item) => state.videoById(item.fileId)?.filepath), [
        'first.mp4',
        'second.mp4',
        'third.mp4',
        'fourth.mp4',
      ]);
      expect(state.probingVideos, isFalse);
    },
  );

  test(
    'removing a container while probing cannot recreate it or leak files',
    () async {
      final state = AppState();
      addTearDown(state.dispose);
      state.addEmptyContainer('removed');
      final id = state.containers.single.id;
      final pending = state.addFilesToContainer(id, [
        'first.mp4',
        'second.mp4',
      ]);
      state.removeContainer(id);
      await pending;
      expect(state.containers, isEmpty);
      expect(state.videos, isEmpty);
      expect(state.probeErrors, isEmpty);
      expect(state.probingVideos, isFalse);
    },
  );

  test(
    'probe errors only retain paths still present in the media library',
    () async {
      final state = AppState();
      addTearDown(state.dispose);
      await state.addVideos(['first.mp4', 'second.mp4']);
      expect(state.probeErrors.keys, containsAll(['first.mp4', 'second.mp4']));
      state.removeVideo(state.videos.first.id);
      expect(state.probeErrors.keys, ['second.mp4']);
      state.clearAllVideos();
      expect(state.probeErrors, isEmpty);
    },
  );
}
