import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/services/multi_window.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an old failed Linux start cannot abort its replacement', () async {
    MultiWindowService.resetForTesting();
    MultiWindowService.debugIsLinux = true;
    final launches = <Completer<Process>>[];
    final firstLaunched = Completer<void>();
    final secondLaunched = Completer<void>();
    MultiWindowService.debugLinuxProcessStarter = (_, _) {
      final launch = Completer<Process>();
      launches.add(launch);
      if (launches.length == 1) firstLaunched.complete();
      if (launches.length == 2) secondLaunched.complete();
      return launch.future;
    };
    addTearDown(() async {
      for (final launch in launches) {
        if (!launch.isCompleted)
          launch.completeError(StateError('test cleanup'));
      }
      await MultiWindowService.closeAll();
      MultiWindowService.resetForTesting();
    });
    const deadline = Duration(seconds: 5);
    final old = MultiWindowService.openPanel(DetachedPanel.ai, lang: 'zh');
    await firstLaunched.future.timeout(deadline);
    await MultiWindowService.closePanel(DetachedPanel.ai);
    final replacement = MultiWindowService.openPanel(
      DetachedPanel.ai,
      lang: 'zh',
    );
    await secondLaunched.future.timeout(deadline);
    launches.first.completeError(StateError('old process failed to spawn'));
    expect(await old.timeout(deadline), isNull);
    expect(MultiWindowService.isOpen(DetachedPanel.ai), isTrue);
    await MultiWindowService.closePanel(DetachedPanel.ai);
    launches.last.completeError(StateError('replacement cancelled by test'));
    expect(await replacement.timeout(deadline), isNull);
  }, skip: !Platform.isLinux);
}
