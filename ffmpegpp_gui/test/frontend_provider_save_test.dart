import 'dart:async';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/ai_settings_mobile.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _DiskConfig extends ConfigService {
  AppConfig _value = AppConfig();
  Future<void> nextFlush = Future.value();
  var flushes = 0;
  @override
  AppConfig get config => _value;
  @override
  Future<void> update(AppConfig Function(AppConfig) transform) async {
    _value = transform(_value);
  }

  @override
  Future<void> flush() {
    flushes++;
    return nextFlush;
  }

  @override
  void dispose() {}
}

class _ProviderState extends AppState {
  final disk = _DiskConfig();
  @override
  ConfigService get configService => disk;
}

void main() {
  testWidgets(
    'provider save waits for disk, keeps a failed draft and allows retry',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = _ProviderState();
      addTearDown(state.dispose);
      state.config
        ..language = 'en'
        ..glassEffect = 'none'
        ..aiProfiles = [
          AiProfile(id: 'provider', name: 'Stored provider', enabled: false),
        ];
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const MobileAiProviderDetailPage(
                        profileId: 'provider',
                      ),
                    ),
                  ),
                  child: const Text('Open provider'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open provider'));
      await tester.pumpAndSettle();
      final pending = Completer<void>();
      addTearDown(() {
        if (!pending.isCompleted) pending.complete();
      });
      state.disk.nextFlush = pending.future;
      final save = find.widgetWithText(FilledButton, 'Save');
      final action = tester.widget<FilledButton>(save).onPressed!;
      action();
      action();
      await tester.pumpAndSettle();
      expect(state.disk.flushes, 1);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MobileAiProviderDetailPage), findsOneWidget);
      pending.completeError(
        const FileSystemException('No space left on device'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MobileAiProviderDetailPage), findsOneWidget);
      expect(
        find.text('Could not save provider. Please try again.'),
        findsOneWidget,
      );
      expect(find.text('Provider saved'), findsNothing);
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      state.disk.nextFlush = Future.value();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(state.disk.flushes, 2);
      expect(find.byType(MobileAiProviderDetailPage), findsNothing);
      expect(find.text('Open provider'), findsOneWidget);
      expect(state.config.aiProfiles.single.name, 'Stored provider');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
  );
}
