import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/plugins_page.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/liquid_glass_fallback.dart';
import 'package:ffmpegpp_gui/widgets/reading_glass_surface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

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

  testWidgets('declared node button opens its information dialog', (
    tester,
  ) async {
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
        child: MaterialApp(theme: AppTheme.light(), home: const PluginsPage()),
      ),
    );
    await tester.pump();

    expect(find.text('声明的节点'), findsOneWidget);
    await tester.tap(find.text('声明的节点'));
    await tester.pumpAndSettle();

    const infoKey = ValueKey('plugin_node_info_org.test.plugin_org.test.node');
    expect(find.byKey(infoKey), findsOneWidget);
    await tester.tap(find.byKey(infoKey));
    await tester.pumpAndSettle();

    expect(find.text('节点信息'), findsOneWidget);
    expect(find.text('Test Node'), findsWidgets);
    expect(find.text('Transforms media'), findsNWidgets(2));
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Node'));
    await tester.pumpAndSettle();
    expect(find.text('节点信息'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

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
        child: MaterialApp(theme: AppTheme.dark(), home: const PluginsPage()),
      ),
    );
    await tester.tap(find.text('声明的节点'));
    await tester.pumpAndSettle();
    final node = find.byKey(
      const ValueKey('plugin_node_card_org.test.plugin_org.test.node'),
    );
    for (final material in CardMaterial.values) {
      state.selectCardMaterial(material);
      await tester.pumpAndSettle();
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
    }
  });
}
