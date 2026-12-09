import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/plugin_marketplace_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/plugins/plugin_market_preferences.dart';
import 'package:ffmpegpp_gui/plugins/plugin_marketplace.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/polygon_morph_loader.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _MarketState extends AppState {
  @override
  final AppConfig config = AppConfig(language: 'zh');
}

http.StreamedResponse _response(Object json) {
  final bytes = utf8.encode(jsonEncode(json));
  return http.StreamedResponse(
    Stream.value(bytes),
    200,
    headers: const {'content-type': 'application/json'},
    contentLength: bytes.length,
  );
}

class _Client extends http.BaseClient {
  _Client(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest) handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);

  @override
  void close() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final size in const [Size(320, 640), Size(1000, 760)]) {
    testWidgets('empty FPP catalog adapts at ${size.width}x${size.height}', (
      tester,
    ) async {
      debugIsMobilePlatformOverride = true;
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => debugIsMobilePlatformOverride = null);
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final support = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('market-ui-'),
      ))!;
      addTearDown(() async {
        await tester.runAsync(() => support.delete(recursive: true));
      });
      final preferences = PluginMarketPreferences(
        supportDirectory: () async => support,
      );
      addTearDown(preferences.dispose);
      await tester.runAsync(preferences.load);
      final state = _MarketState();
      addTearDown(state.dispose);
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      final release = Completer<void>();
      final modulesLoaded = Completer<void>();
      final client = _Client((request) async {
        await release.future;
        if (request.url.path.endsWith('/repo.json')) {
          return _response({
            'schema_version': 1,
            'id': 'org.ffmpegpp.marketplace',
            'name': 'FFmpeg Plus Plus 插件市场',
            'description': '由社区维护的 FFmpeg Plus Plus 插件源码索引。',
            'homepage': 'https://github.com/lvbaoshigao/FPP_Plugin',
            'modules': 'modules.json',
          });
        }
        modulesLoaded.complete();
        return _response({
          'schema_version': 1,
          'repository': 'org.ffmpegpp.marketplace',
          'modules': <Object>[],
        });
      });
      final marketplace = PluginMarketplace(client: client);
      addTearDown(marketplace.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: PluginMarketplacePage(
              preferences: preferences,
              marketplace: marketplace,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('plugin_market_loading')),
        findsOneWidget,
      );
      final loader = find.byType(PolygonMorphLoader);
      expect(loader, findsOneWidget);
      final loadingSliver = tester.widget<SliverFillRemaining>(
        find.byKey(const ValueKey('plugin_market_loading')),
      );
      final remainingRect = tester.getRect(find.byWidget(loadingSliver.child!));
      final loaderRect = tester.getRect(loader);
      expect(loaderRect.center.dx, closeTo(remainingRect.center.dx, 0.1));
      expect(loaderRect.center.dy, closeTo(remainingRect.center.dy, 0.1));
      expect(loaderRect.bottom, lessThanOrEqualTo(size.height));
      expect(find.text('没有匹配的插件'), findsNothing);
      release.complete();
      await tester.runAsync(() => modulesLoaded.future);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('plugin_market_loading')), findsNothing);
      await tester.drag(
        find.byKey(const ValueKey('plugin_market_scroll')),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();

      expect(find.text('此软件源暂未发布插件'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin_market_search')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
