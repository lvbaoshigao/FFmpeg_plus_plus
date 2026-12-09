import 'package:ffmpegpp_gui/services/progress_feature_availability.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Fluid Cloud settings availability', () {
    test('keeps ColorOS entry visible when the provider is unreachable', () {
      expect(
        shouldShowFluidCloudProgressSetting({
          'colorOs': true,
          'intentShareAvailable': false,
        }),
        isTrue,
      );
      expect(shouldShowFluidCloudProgressSetting({'colorOs': false}), isFalse);
      expect(shouldShowFluidCloudProgressSetting(null), isFalse);
    });

    test('debug sample integration enables progress without formal config', () {
      final status = <String, Object?>{
        'colorOs': true,
        'debugBuild': true,
        'usingDemoTemplate': true,
        'testModeAvailable': true,
        'integrationConfigured': false,
        'integrationAvailable': true,
        'intentShareAvailable': true,
      };
      expect(isFluidCloudIntegrationConfigured(status), isFalse);
      expect(canEnableFluidCloudProgress(status), isTrue);
    });

    test('Android 16 live updates can work without the OPPO provider', () {
      expect(
        canEnableFluidCloudProgress({
          'colorOs': true,
          'integrationAvailable': true,
          'intentShareAvailable': false,
          'liveUpdatesSupported': true,
        }),
        isTrue,
      );
    });

    test(
      'standard Live Update is independent of OPPO production authorization',
      () {
        expect(
          canEnableFluidCloudProgress({
            'colorOs': true,
            'debugBuild': false,
            'integrationConfigured': false,
            'integrationAvailable': false,
            'intentShareAvailable': false,
            'liveUpdatesSupported': true,
          }),
          isTrue,
        );
      },
    );

    test('missing integration or both routes disables progress', () {
      expect(
        canEnableFluidCloudProgress({
          'colorOs': true,
          'integrationAvailable': false,
          'intentShareAvailable': true,
          'liveUpdatesSupported': false,
        }),
        isFalse,
      );
      expect(
        canEnableFluidCloudProgress({
          'colorOs': true,
          'integrationAvailable': true,
          'intentShareAvailable': false,
          'liveUpdatesSupported': false,
        }),
        isFalse,
      );
    });
  });
}
