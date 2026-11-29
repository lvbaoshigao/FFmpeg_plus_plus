import 'dart:async';

import 'package:ffmpegpp_gui/plugins/plugin_permissions.dart';
import 'package:ffmpegpp_gui/plugins/plugin_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final expired in [false, true]) {
    testWidgets('budget owns late source failures after an initial '
        '${expired ? 'timeout' : 'cancellation'}', (tester) async {
      final source = Completer<int>();
      final budget = PluginInvocationBudget(expired ? 0 : 1000);
      await expectLater(
        budget.wait(source.future, () {
          if (!expired) {
            throw const PluginException('Disabled', code: 'cancelled');
          }
        }),
        throwsA(
          isA<PluginException>().having(
            (error) => error.code,
            'code',
            expired ? 'timeout' : 'cancelled',
          ),
        ),
      );
      // The operation was already started before wait received its Future.
      source.completeError(StateError('late native or socket failure'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  test('budget still propagates an active source failure', () async {
    final source = Completer<int>();
    final budget = PluginInvocationBudget(1000);
    final error = StateError('source failure');
    final result = expectLater(
      budget.wait(source.future, () {}),
      throwsA(same(error)),
    );
    source.completeError(error);
    await result;
  });
}
