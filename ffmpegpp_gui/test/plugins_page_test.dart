import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/plugins_page.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:ffmpegpp_gui/widgets/reading_glass_surface.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
    await File('${directory.path}/plugin-nodes-$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
  });
}

class _Manager extends ChangeNotifier implements PluginManager {
  _Manager(this.plugins);

  @override
  final List<InstalledPlugin> plugins;

  @override
  bool get featureEnabled => true;

  @override
  bool get runtimeAvailable => true;

  @override
  bool isActive(String id, {int? generation}) => true;

  @override
  InstalledPlugin? plugin(String id) =>
      plugins.where((item) => item.manifest.id == id).firstOrNull;

  @override
  Future<void> setNodeEnabled(
    String pluginId,
    String nodeId,
    bool enabled,
  ) async {
    final index = plugins.indexWhere((item) => item.manifest.id == pluginId);
    final current = plugins[index];
    final nodes = {...current.enabledNodeIds};
    enabled ? nodes.add(nodeId) : nodes.remove(nodeId);
    plugins[index] = InstalledPlugin(
      manifest: current.manifest,
      enabled: current.enabled,
      enabledNodeIds: nodes,
    );
    notifyListeners();
  }

  @override
  Future<void> setEnabled(
    String id,
    bool enabled, {
    bool previewAcknowledged = false,
    Set<String> grantedPermissions = const {},
  }) async {
    final index = plugins.indexWhere((item) => item.manifest.id == id);
    final current = plugins[index];
    plugins[index] = InstalledPlugin(
      manifest: current.manifest,
      enabled: enabled,
      enabledNodeIds: current.enabledNodeIds,
      grantedPermissions: grantedPermissions,
    );
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _State extends AppState {
  _State(this._manager, {String language = 'zh'}) : super() {
    config
      ..language = language
      ..pluginsEnabled = true;
  }

  final _Manager? _manager;

  @override
  PluginManager? get plugins => _manager;

  @override
  final AppConfig config = AppConfig()..pluginsEnabled = true;

  void selectCardMaterial(CardMaterial material) {
    config.cardMaterial = material;
    notifyListeners();
  }
}

InstalledPlugin _plugin() {
  const node = PluginNodeDefinition(
    id: 'org.test.node',
    name: 'Test Node',
    fun: 'Transforms media',
    isLogic: false,
    inputTypes: ['video'],
    outputType: 'video',
  );
  return InstalledPlugin(
    manifest: const PluginManifest(
      id: 'org.test.plugin',
      appVersion: '*',
      basicInfo: PluginBasicInfo(
        name: 'Test Plugin',
        version: '1.0.0',
        isPreview: false,
        summary: 'A plugin used by the node UI test.',
      ),
      nodes: [node],
    ),
    enabled: true,
  );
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
    'node configuration keeps node controls without a duplicate list',
    (tester) async {
      final manager = _Manager([_plugin()]);
      final state = _State(manager);
      addTearDown(state.dispose);
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      tester.view
        ..physicalSize = const Size(800, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const PluginsPage(),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('声明的节点'), findsNothing);
      expect(find.byType(ExpansionTile), findsNothing);
      expect(find.text('节点配置'), findsOneWidget);
      await tester.tap(find.text('节点配置'));
      await tester.pumpAndSettle();

      expect(find.text('声明的节点'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(
        manager.plugin('org.test.plugin')!.isNodeEnabled('org.test.node'),
        isFalse,
      );
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(
        manager.plugin('org.test.plugin')!.isNodeEnabled('org.test.node'),
        isTrue,
      );

      const infoKey = ValueKey(
        'plugin_node_info_org.test.plugin_org.test.node',
      );
      expect(find.byKey(infoKey), findsOneWidget);
      await tester.tap(find.byKey(infoKey));
      await tester.pumpAndSettle();

      expect(find.text('节点信息'), findsOneWidget);
      expect(find.text('Test Node'), findsWidgets);
      expect(find.text('Transforms media'), findsNWidgets(2));
      await tester.tap(find.text('关闭').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test Node'));
      await tester.pumpAndSettle();
      expect(find.text('节点信息'), findsOneWidget);
      await tester.tap(find.text('关闭').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('关闭').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('禁用插件'));
      await tester.pumpAndSettle();
      expect(manager.plugin('org.test.plugin')!.enabled, isFalse);
      expect(find.text('启用插件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Chinese fallback keeps plugin UI localized for zh-Hant', (
    tester,
  ) async {
    final state = _State(null, language: 'zh-Hant');
    addTearDown(state.dispose);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    tester.view
      ..physicalSize = const Size(800, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(theme: AppTheme.light(), home: const PluginsPage()),
      ),
    );
    await tester.pump();

    expect(find.text('插件管理器尚未初始化'), findsOneWidget);
    expect(find.text('Plugin manager is not initialized.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'node dialog keeps solid fallback with high contrast and large text',
    (tester) async {
      final manager = _Manager([_plugin()]);
      final state = _State(manager)
        ..selectCardMaterial(CardMaterial.transparentLiquidGlass);
      addTearDown(manager.dispose);
      addTearDown(state.dispose);
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      tester.view
        ..physicalSize = const Size(1000, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                highContrast: true,
                textScaler: const TextScaler.linear(2),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: const PluginsPage(),
          ),
        ),
      );
      await tester.ensureVisible(find.text('节点配置'));
      await tester.tap(find.text('节点配置'));
      await tester.pumpAndSettle();
      final surface = find.byKey(const ValueKey('plugin_page_dialog_surface'));
      expect(
        find.descendant(of: surface, matching: find.byType(BackdropFilter)),
        findsNothing,
      );
      expect(
        find.descendant(
          of: surface,
          matching: find.byType(ReadingGlassSurface),
        ),
        findsNothing,
      );
      expect(find.text('Test Node'), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('nested node surface follows each configured card material', (
    tester,
  ) async {
    final manager = _Manager([_plugin()]);
    final state = _State(manager);
    addTearDown(manager.dispose);
    addTearDown(state.dispose);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    tester.view
      ..physicalSize = const Size(800, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: _captureTheme(AppTheme.dark()),
          builder: (context, child) =>
              RepaintBoundary(key: _captureKey, child: child!),
          home: const PluginsPage(),
        ),
      ),
    );
    await tester.tap(find.text('节点配置'));
    await tester.pumpAndSettle();
    final node = find.byKey(
      const ValueKey('plugin_node_card_org.test.plugin_org.test.node'),
    );
    const surfaceKey = ValueKey('plugin_page_dialog_surface');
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
        reason: 'dialog ${material.name}',
      );
      expect(
        modalLayers(ReadingGlassSurface),
        material == CardMaterial.transparentLiquidGlass ? 1 : 0,
        reason: 'dialog ${material.name}',
      );
      expect(
        modalLayers(LiquidGlassBackdrop),
        material == CardMaterial.liquidGlass ? 1 : 0,
        reason: 'dialog ${material.name}',
      );
      final blur = find.descendant(
        of: node,
        matching: find.byType(BackdropFilter),
      );
      expect(
        blur,
        material == CardMaterial.frosted || material == CardMaterial.liquidGlass
            ? findsWidgets
            : findsNothing,
        reason: material.name,
      );
      expect(
        find.descendant(of: node, matching: find.byType(ReadingGlassSurface)),
        material == CardMaterial.transparentLiquidGlass
            ? findsOneWidget
            : findsNothing,
        reason: material.name,
      );
      expect(
        find.descendant(of: node, matching: find.byType(LiquidGlassBackdrop)),
        material == CardMaterial.liquidGlass ? findsOneWidget : findsNothing,
        reason: material.name,
      );
      expect(tester.takeException(), isNull);
      await _capture(tester, 'dialog-dark-${material.name}');
    }
  });
}
