import 'dart:async';

import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/services/refresh_rate.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ffmpegpp/android');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    debugIsAndroidPlatformOverride = true;
  });
  tearDown(() {
    debugIsAndroidPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('disabling wins over an older refresh-rate lookup', () async {
    final queried = Completer<void>();
    final maximum = Completer<double>();
    final applied = <double>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'maxRefreshRate') {
        queried.complete();
        return maximum.future;
      }
      applied.add((call.arguments['rate'] as num).toDouble());
      return true;
    });
    final enabling = RefreshRate.applyEnabled(true);
    await queried.future;
    expect(await RefreshRate.applyEnabled(false), isTrue);
    maximum.complete(144);
    expect(await enabling, isFalse);
    expect(applied, [0.0]);
  });

  test(
    'a newer lookup wins when enabled requests finish out of order',
    () async {
      final first = Completer<double>();
      final second = Completer<double>();
      final bothQueried = Completer<void>();
      final applied = <double>[];
      var lookups = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'maxRefreshRate') {
          if (++lookups == 1) return first.future;
          bothQueried.complete();
          return second.future;
        }
        applied.add((call.arguments['rate'] as num).toDouble());
        return true;
      });
      final older = RefreshRate.applyEnabled(true);
      final newer = RefreshRate.applyEnabled(true);
      await bothQueried.future;
      second.complete(120);
      expect(await newer, isTrue);
      first.complete(60);
      expect(await older, isFalse);
      expect(applied, [120.0]);
    },
  );

  test('nonfinite native rates are rejected', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => double.nan);
    expect(await RefreshRate.maxRefreshRate(), isNull);
  });
}
