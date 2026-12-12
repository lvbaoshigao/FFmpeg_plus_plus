import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/plugin_marketplace_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/plugins/plugin_market_preferences.dart';
import 'package:ffmpegpp_gui/plugins/plugin_marketplace.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:ffmpegpp_gui/widgets/reading_glass_surface.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

final _captureDirectory = Platform.environment['PLUGIN_UI_CAPTURE'];
const _captureKey = ValueKey('plugin-ui-capture');

ThemeData _captureTheme(ThemeData theme) => _captureDirectory == null
    ? theme
    : theme.brightness == Brightness.dark
    ? AppTheme.dark(fontFamily: 'PluginUiVerification')
    : AppTheme.light(fontFamily: 'PluginUiVerification');

Future<void> _capture(WidgetTester tester, String name) async {
  if (_captureDirectory == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final directory = await Directory(_captureDirectory!)
        .create(recursive: true);
    await File('${directory.path}/plugin-market-$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
  });
}

class _MarketState extends AppState {
  @override
  final AppConfig config = AppConfig(language: 'zh');

  void selectCardMaterial(CardMaterial material) {
    config.cardMaterial = material;
    notifyListeners();
  }
}

class _MemoryPreferences extends PluginMarketPreferences {
  final _sources = [
    PluginRepositorySource(defaultPluginRepositoryUrl),
    PluginRepositorySource('https://example.test/repo.json'),
  ];

  @override
  List<PluginRepositorySource> get sources => List.unmodifiable(_sources);

  @override
  Future<void> load() async {}

  @override
  Future<String?> tokenFor(PluginRepositorySource source) async => null;

  @override
  Future<void> addSource(
    PluginRepositorySource source, {
    bool hideWarning = false,
  }) async {
    _sources.add(source);
    notifyListeners();
  }

  @override
  Future<void> removeSource(PluginRepositorySource source) async {
    _sources.remove(source);
    notifyListeners();
  }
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
  setUpAll(() async {
    if (_captureDirectory == null) return;
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    final fontPath = Platform.environment['PLUGIN_UI_FONT'];
    if (fontPath != null) {
      for (final family in ['PluginUiVerification', 'monospace']) {
        await (FontLoader(
              family,
            )..addFont(File(fontPath).readAsBytes().then(ByteData.sublistView)))
            .load();
      }
    }
  });

  testWidgets(
    'repository failure stays visible and retry reloads the catalog',
    (tester) async {
      debugIsMobilePlatformOverride = false;
      addTearDown(() => debugIsMobilePlatformOverride = null);
      tester.view
        ..physicalSize = const Size(1000, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final preferences = _MemoryPreferences();
      final state = _MarketState();
      var fail = true;
      var requests = 0;
      final marketplace = PluginMarketplace(
        client: _Client((request) async {
          requests++;
          if (fail) {
            throw const PluginMarketplaceException(
              'Test repository unavailable',
              code: 'test_failure',
            );
          }
          if (request.url.path.endsWith('/repo.json')) {
            return _response({
              'schema_version': 1,
              'id': 'org.test.market',
              'name': 'Test repository',
              'description': 'A repository used by the plugin UI tests.',
              'homepage': 'https://example.test/',
              'modules': 'modules.json',
            });
          }
          return _response({
            'schema_version': 1,
            'repository': 'org.test.market',
            'modules': <Object>[],
          });
        }),
      );
      addTearDown(preferences.dispose);
      addTearDown(state.dispose);
      addTearDown(marketplace.dispose);
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: PluginMarketplacePage(
              preferences: preferences,
              marketplace: marketplace,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('部分软件源读取失败'), findsOneWidget);
      expect(find.textContaining('Test repository unavailable'), findsWidgets);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byKey(const ValueKey('plugin_market_loading')), findsNothing);
      final previousRequests = requests;
      fail = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(requests, greaterThan(previousRequests));
      expect(
        find.text('部分软件源读取失败'),
        findsNothing,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((text) => text.data)
            .join(' | '),
      );
      expect(find.text('此软件源暂未发布插件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'source management follows every material in ${brightness.name}',
      (tester) async {
        debugIsMobilePlatformOverride = false;
        addTearDown(() => debugIsMobilePlatformOverride = null);
        tester.view
          ..physicalSize = const Size(1000, 900)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final preferences = _MemoryPreferences();
        final state = _MarketState();
        final marketplace = PluginMarketplace(
          client: _Client((request) async {
            if (request.url.path.endsWith('/repo.json')) {
              return _response({
                'schema_version': 1,
                'id': 'org.test.market',
                'name': 'Test repository',
                'description': 'A repository used by the plugin UI tests.',
                'homepage': 'https://example.test/',
                'modules': 'modules.json',
              });
            }
            return _response({
              'schema_version': 1,
              'repository': 'org.test.market',
              'modules': <Object>[],
            });
          }),
        );
        addTearDown(preferences.dispose);
        addTearDown(state.dispose);
        addTearDown(marketplace.dispose);
        addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
        await tester.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: state,
            child: MaterialApp(
              theme: _captureTheme(
                brightness == Brightness.dark
                    ? AppTheme.dark()
                    : AppTheme.light(),
              ),
              builder: (context, child) =>
                  RepaintBoundary(key: _captureKey, child: child!),
              home: PluginMarketplacePage(
                preferences: preferences,
                marketplace: marketplace,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('管理软件源'));
        await tester.pumpAndSettle();
        expect(find.text('软件源'), findsOneWidget);
        expect(find.text('默认源'), findsOneWidget);
        expect(find.byTooltip('移除此源'), findsOneWidget);
        const surfaceKey = ValueKey('plugin_market_source_dialog_surface');
        final surface = find.byKey(surfaceKey);
        expect(surface, findsOneWidget);
        expect(
          tester.widget<Dialog>(find.byType(Dialog)).backgroundColor,
          Colors.transparent,
        );
        for (final material in CardMaterial.values) {
          state.selectCardMaterial(material);
          await tester.pumpAndSettle();
          int modalLayers(Type type) => find
              .descendant(of: surface, matching: find.byType(type))
              .evaluate()
              .where(
                (element) =>
                    element.findAncestorWidgetOfExactType<AppCard>()?.key ==
                    surfaceKey,
              )
              .length;
          expect(
            modalLayers(BackdropFilter) > 0,
            material == CardMaterial.frosted ||
                material == CardMaterial.liquidGlass,
            reason: material.name,
          );
          expect(
            modalLayers(ReadingGlassSurface),
            material == CardMaterial.transparentLiquidGlass ? 1 : 0,
            reason: material.name,
          );
          expect(
            modalLayers(LiquidGlassBackdrop),
            material == CardMaterial.liquidGlass ? 1 : 0,
            reason: material.name,
          );
          await _capture(tester, 'sources-${brightness.name}-${material.name}');
        }
        await tester.tap(find.byTooltip('移除此源'));
        await tester.pumpAndSettle();
        expect(find.text('移除软件源？'), findsOneWidget);
        await tester.tap(find.text('移除'));
        await tester.pumpAndSettle();
        expect(preferences.sources, hasLength(1));
        expect(find.byTooltip('移除此源'), findsNothing);
        await tester.tap(find.text('添加软件源'));
        await tester.pumpAndSettle();
        expect(find.text('添加自定义软件源'), findsOneWidget);
        await tester.enterText(
          find
              .descendant(
                of: find.byKey(surfaceKey).last,
                matching: find.byType(TextField),
              )
              .first,
          'https://added.test/repo.json',
        );
        await tester.tap(find.text('添加'));
        await tester.pumpAndSettle();
        expect(preferences.sources, hasLength(2));
        expect(find.text('https://added.test/repo.json'), findsOneWidget);
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        expect(find.byKey(surfaceKey), findsNothing);
        expect(find.byTooltip('刷新软件源'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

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
            theme: _captureTheme(AppTheme.light()),
            builder: (context, child) => RepaintBoundary(
              key: _captureKey,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2),
                  disableAnimations: true,
                ),
                child: child!,
              ),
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
      expect(find.byType(LinearProgressIndicator), findsNothing);
      final loading = tester.getSize(
        find.byKey(const ValueKey('plugin_market_loading')),
      );
      expect(loading.width, lessThanOrEqualTo(24));
      expect(loading.height, lessThanOrEqualTo(24));
      final refresh = tester.widget<IconButton>(
        find.ancestor(
          of: find.byKey(const ValueKey('plugin_market_loading')),
          matching: find.byType(IconButton),
        ),
      );
      expect(refresh.onPressed, isNull);
      expect(find.text('没有匹配的插件'), findsNothing);
      await _capture(tester, 'loading-${size.width.toInt()}');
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
