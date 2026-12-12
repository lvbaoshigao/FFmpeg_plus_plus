import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../platform/app_platform.dart';
import '../plugins/plugin_manager.dart';
import '../plugins/plugin_manifest.dart';
import '../plugins/plugin_market_preferences.dart';
import '../plugins/plugin_marketplace.dart';
import '../providers/app_state.dart';
import '../services/update_service.dart' as updater;
import '../widgets/adaptive_top_bar.dart';
import '../widgets/app_alert_dialog.dart';
import '../widgets/app_card.dart';
import '../widgets/app_icon.dart';
import '../widgets/app_search_field.dart';
import '../widgets/glass_panel.dart';
import '../widgets/mobile_nav_scope.dart';
import '../widgets/mobile_top_bar.dart';
import '../widgets/polygon_morph_loader.dart';
import '../widgets/toast.dart';
import '../widgets/wallpaper_background.dart';
import '../widgets/window_chrome.dart';

/// Source management uses the same material as the surrounding plugin cards.
/// AppModalSurface retains keyboard avoidance while AppCard owns the backdrop.
class _SourceDialog extends StatelessWidget {
  const _SourceDialog({
    required this.title,
    required this.content,
    required this.actions,
  });

  final Widget title;
  final Widget content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final modal = DialogTheme.of(context);
    return DialogTheme(
      data: modal.copyWith(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      child: AppModalSurface(
        child: AppCard(
          key: const ValueKey('plugin_market_source_dialog_surface'),
          style: SurfaceStyle.theme,
          radius: 28,
          padding: EdgeInsets.zero,
          child: DialogTheme(
            data: modal,
            child: SingleChildScrollView(
              child: SizedBox(
                width: modal.constraints?.maxWidth ?? 560,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        header: true,
                        namesRoute: true,
                        child: DefaultTextStyle(
                          style:
                              modal.titleTextStyle ??
                              theme.textTheme.titleLarge!,
                          child: title,
                        ),
                      ),
                      const SizedBox(height: 8),
                      DefaultTextStyle(
                        style:
                            modal.contentTextStyle ??
                            theme.textTheme.bodyMedium!,
                        child: content,
                      ),
                      const SizedBox(height: 24),
                      for (var i = 0; i < actions.length; i++) ...[
                        if (i > 0) const SizedBox(height: 8),
                        AppDialogAction(
                          role: i == actions.length - 1
                              ? AppDialogActionRole.primary
                              : AppDialogActionRole.cancel,
                          child: actions[i],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PluginMarketplacePage extends StatefulWidget {
  const PluginMarketplacePage({
    super.key,
    required this.preferences,
    this.marketplace,
  });

  final PluginMarketPreferences preferences;
  final PluginMarketplace? marketplace;

  @override
  State<PluginMarketplacePage> createState() => _PluginMarketplacePageState();
}

class _PluginMarketplacePageState extends State<PluginMarketplacePage> {
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  PluginMarketplace? _marketplace;
  final Map<String, PluginRepositoryCatalog> _catalogs = {};
  final Map<String, String> _errors = {};
  final Set<String> _refreshing = {};
  String? _selectedSourceKey;
  String _query = '';
  String? _busyModuleId;
  int _downloadedBytes = 0;
  int? _downloadTotal;
  bool _initializing = true;
  bool _refreshingAll = false;

  bool get _loadingSources =>
      _initializing || _refreshingAll || _refreshing.isNotEmpty;

  bool get _zh => context.read<AppState>().config.language == 'zh';
  String get _language => context.read<AppState>().config.language;
  PluginManager? get _manager => context.read<AppState>().plugins;
  PluginMarketPreferences get _preferences => widget.preferences;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    if (widget.marketplace == null) _marketplace?.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    try {
      await _preferences.load();
      if (!mounted) return;
      final injected = widget.marketplace;
      if (injected != null) {
        _marketplace = injected;
      } else {
        final support = await getApplicationSupportDirectory();
        if (!mounted) return;
        _marketplace = PluginMarketplace(
          cacheDirectory: Directory(
            '${support.path}${Platform.pathSeparator}plugin_marketplace_cache',
          ),
        );
      }
      if (!mounted) return;
      setState(() => _initializing = false);
      await _refreshAll();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _errors['preferences'] = '$error';
      });
    }
  }

  Future<void> _refreshAll() async {
    if (_refreshingAll || _marketplace == null) return;
    setState(() => _refreshingAll = true);
    try {
      await Future.wait(_preferences.sources.map(_refreshSource));
    } finally {
      if (mounted) setState(() => _refreshingAll = false);
    }
  }

  Future<void> _refreshSource(PluginRepositorySource source) async {
    final key = source.key;
    if (_refreshing.contains(key) || _marketplace == null) return;
    setState(() {
      _refreshing.add(key);
      _errors.remove(key);
    });
    try {
      final token = await _preferences.tokenFor(source);
      final catalog = await _marketplace!.loadSource(source, token: token);
      if (!mounted) return;
      setState(() {
        _catalogs[key] = catalog;
        if (catalog.error case final error?) {
          _errors[key] = error;
        } else {
          _errors.remove(key);
        }
      });
    } catch (error) {
      if (mounted) setState(() => _errors[key] = '$error');
    } finally {
      if (mounted) setState(() => _refreshing.remove(key));
    }
  }

  List<({PluginMarketModule module, PluginRepositoryCatalog catalog})>
  get _visibleModules {
    final query = _query.trim().toLowerCase();
    final results =
        <({PluginMarketModule module, PluginRepositoryCatalog catalog})>[];
    for (final source in _preferences.sources) {
      if (_selectedSourceKey != null && source.key != _selectedSourceKey) {
        continue;
      }
      final catalog = _catalogs[source.key];
      if (catalog == null) continue;
      for (final module in catalog.modules) {
        final haystack = [
          module.id,
          module.name,
          module.summary,
          module.author,
          ...module.tags,
        ].join(' ').toLowerCase();
        if (query.isEmpty || haystack.contains(query)) {
          results.add((module: module, catalog: catalog));
        }
      }
    }
    return results;
  }

  bool _isGithub(PluginRepositorySource source) =>
      Uri.parse(source.location).host == 'github.com';

  String _sourceLabel(PluginRepositorySource source) =>
      Uri.tryParse(source.location)?.host ?? source.location;

  Future<T?> _showSourceDialog<T>({required WidgetBuilder builder}) async {
    ModalRoute<T>? route;
    final result = await showDialog<T>(
      context: context,
      builder: (dialogContext) {
        route = ModalRoute.of<T>(dialogContext);
        return builder(dialogContext);
      },
    );
    // The pop result precedes the exit animation. Keep form controllers alive
    // until their fields are unmounted before the caller's finally disposes them.
    await route?.completed;
    return result;
  }

  Future<void> _manageSources() async {
    var changed = false;
    await _showSourceDialog<void>(
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refreshDialog) => _SourceDialog(
          title: Text(_zh ? '软件源' : 'Repositories'),
          content: SizedBox(
            width: 520,
            child: AnimatedBuilder(
              animation: _preferences,
              builder: (context, _) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _zh ? '默认源使用 FPP_Plugin 市场协议。GitHub 私有源需要你自己的只读访问令牌。' : 'The default uses the FPP_Plugin registry protocol. Private GitHub sources need your own read-only token.',
                  ),
                  const SizedBox(height: 12),
                  for (final source in _preferences.sources)
                    _sourceRow(source, onChanged: () => changed = true),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      if (await _addSource() && dialogContext.mounted) {
                        changed = true;
                        refreshDialog(() {});
                      }
                    },
                    icon: const AppIcon(Icons.add),
                    label: Text(_zh ? '添加软件源' : 'Add repository'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(_zh ? '完成' : 'Done'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || !changed) return;
    setState(() {
      _selectedSourceKey = null;
      _catalogs.clear();
      _errors.clear();
    });
    await _refreshAll();
  }

  Widget _sourceRow(
    PluginRepositorySource source, {
    required VoidCallback onChanged,
  }) {
    final isDefault = PluginMarketPreferences.isDefaultSource(source);
    final catalog = _catalogs[source.key];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppIcon(
                Icons.storefront_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      catalog?.name ?? _sourceLabel(source),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    SelectableText(
                      source.location,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (isDefault)
                      Text(
                        _zh ? '默认源' : 'Default',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                  ],
                ),
              ),
              if (_isGithub(source))
                IconButton(
                  tooltip: _zh ? '管理访问令牌' : 'Manage access token',
                  onPressed: () async {
                    await _editToken(source);
                    if (mounted) onChanged();
                  },
                  icon: const AppIcon(Icons.key_outlined),
                ),
              if (!isDefault)
                IconButton(
                  tooltip: _zh ? '移除此源' : 'Remove repository',
                  onPressed: () async {
                    if (!await _confirmRemoveSource(source) || !mounted) return;
                    try {
                      await _preferences.removeSource(source);
                      onChanged();
                    } catch (error) {
                      if (mounted) {
                        showToast(context, error, type: ToastType.error);
                      }
                    }
                  },
                  icon: AppIcon(
                    Icons.delete_outline,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<bool> _confirmRemoveSource(PluginRepositorySource source) async =>
      await _showSourceDialog<bool>(
        builder: (ctx) => _SourceDialog(
          title: Text(_zh ? '移除软件源？' : 'Remove repository?'),
          content: Text(source.location),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_zh ? '移除' : 'Remove'),
            ),
          ],
        ),
      ) ??
      false;

  Future<bool> _addSource() async {
    final location = TextEditingController();
    final ref = TextEditingController(text: 'main');
    var hideWarning = false;
    try {
      final result =
          await _showSourceDialog<
            ({PluginRepositorySource source, bool hideWarning})
          >(
            builder: (ctx) => StatefulBuilder(
              builder: (ctx, refreshDialog) => _SourceDialog(
                title: Text(_zh ? '添加自定义软件源' : 'Add custom repository'),
                content: SizedBox(
                  width: 480,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: location,
                        autofocus: true,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(
                          labelText: _zh
                              ? '仓库链接或 repo.json URL'
                              : 'Repository URL or repo.json URL',
                          hintText: 'https://github.com/owner/repository',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: ref,
                        decoration: InputDecoration(
                          labelText: _zh ? '分支或提交' : 'Branch or commit',
                        ),
                      ),
                      if (!_preferences.hideSourceWarning) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AppIcon(
                                Icons.warning_amber_rounded,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onErrorContainer,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _zh
                                      ? '自定义软件源无法保证其安全性。请确保你完全信任该仓库的所有内容。插件安装后仍会检查包格式和权限；启用插件前会再次要求确认。'
                                      : 'Custom software sources cannot be guaranteed safe. Continue only if you fully trust everything in this repository. Packages still go through format and permission validation, and enabling a plugin requires a separate confirmation.',
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onErrorContainer,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            _zh ? '不再显示此提示' : 'Do not show this warning again',
                          ),
                          value: hideWarning,
                          onChanged: (value) =>
                              refreshDialog(() => hideWarning = value == true),
                        ),
                      ],
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(_zh ? '取消' : 'Cancel'),
                  ),
                  FilledButton(
                    onPressed: () {
                      try {
                        final source = PluginRepositorySource(
                          location.text,
                          ref: ref.text.trim(),
                        );
                        Navigator.pop(ctx, (
                          source: source,
                          hideWarning: hideWarning,
                        ));
                      } catch (error) {
                        showToast(ctx, error, type: ToastType.error);
                      }
                    },
                    child: Text(_zh ? '添加' : 'Add'),
                  ),
                ],
              ),
            ),
          );
      if (result == null || !mounted) return false;
      await _preferences.addSource(
        result.source,
        hideWarning: result.hideWarning,
      );
      if (mounted) {
        showToast(
          context,
          _zh ? '软件源已添加' : 'Repository added',
          type: ToastType.success,
        );
      }
      return true;
    } catch (error) {
      if (mounted) showToast(context, error, type: ToastType.error);
      return false;
    } finally {
      location.dispose();
      ref.dispose();
    }
  }

  Future<void> _editToken(PluginRepositorySource source) async {
    final isZh = _zh;
    String? existing;
    try {
      existing = await _preferences.tokenFor(source);
    } catch (error) {
      if (mounted) showToast(context, error, type: ToastType.error);
      return;
    }
    if (!mounted) return;
    final controller = TextEditingController(text: existing);
    try {
      final token = await _showSourceDialog<String>(
        builder: (ctx) => _SourceDialog(
          title: Text(isZh ? 'GitHub 只读访问令牌' : 'GitHub read-only token'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isZh
                      ? '仅请求此仓库 Contents: Read 权限。令牌保存到系统安全存储，不会写入软件源配置或日志。留空并保存可删除令牌。'
                      : 'Use a fine-grained token with Contents: Read for this repository. It stays in system secure storage and is never written to repository settings or logs. Save an empty value to remove it.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: isZh ? '访问令牌' : 'Access token',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(isZh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text.trim()),
              child: Text(isZh ? '保存' : 'Save'),
            ),
          ],
        ),
      );
      if (token == null || !mounted) return;
      await _preferences.saveToken(source, token);
      if (mounted) {
        showToast(
          context,
          token.isEmpty
              ? (isZh ? '访问令牌已移除' : 'Token removed')
              : (isZh ? '访问令牌已安全保存' : 'Token saved securely'),
          type: ToastType.success,
        );
      }
    } catch (error) {
      if (mounted) showToast(context, error, type: ToastType.error);
    } finally {
      controller.dispose();
    }
  }

  Future<void> _install(
    PluginMarketModule module,
    PluginRepositoryCatalog catalog,
  ) async {
    final manager = _manager;
    if (manager == null) {
      showToast(
        context,
        _zh ? '插件管理器尚未初始化' : 'Plugin manager is not initialized',
        type: ToastType.error,
      );
      return;
    }
    if (!module.compatibleWith(updater.currentVersion)) {
      showToast(
        context,
        _zh
            ? '此插件与当前应用版本或 API 不兼容'
            : 'This plugin is incompatible with the current app version or API',
        type: ToastType.warning,
      );
      return;
    }
    if (_busyModuleId != null) return;
    setState(() {
      _busyModuleId = module.id;
      _downloadedBytes = 0;
      _downloadTotal = null;
    });
    try {
      // Registry access and author source access have separate GitHub scopes.
      final authorSource = PluginRepositorySource(module.sourceRepo.toString());
      final token = await _preferences.tokenFor(authorSource);
      final bytes = await _marketplace!.downloadPackage(
        module,
        token: token,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _downloadedBytes = received;
            _downloadTotal = total;
          });
        },
      );
      if (!mounted) return;
      if (bytes.length > 16 * 1024 * 1024) {
        throw const FormatException('Plugin package exceeds the 16 MiB limit.');
      }
      final inspection = await manager.inspectPackage(
        Uint8List.fromList(bytes),
      );
      if (!mounted) return;
      if (inspection.manifest.id != module.id ||
          inspection.manifest.version != module.version ||
          inspection.manifest.apiVersion != module.apiVersion) {
        throw const FormatException(
          'Downloaded package identity or version does not match the repository entry.',
        );
      }
      final isZh = _zh;
      final language = _language;
      final accepted =
          await showDialog<bool>(
            context: context,
            builder: (ctx) => AppAlertDialog(
              scrollable: true,
              title: Text(isZh ? '检查插件安装内容' : 'Review plugin package'),
              content: SizedBox(
                width: 480,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      inspection.manifest.displayName(language),
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'v${inspection.manifest.version} · API ${inspection.manifest.apiVersion} · ${inspection.filePaths.length} ${isZh ? '个文件' : 'files'}',
                    ),
                    if (inspection.manifest.summary.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(inspection.manifest.summary),
                    ],
                    const SizedBox(height: 12),
                    Text(
                      isZh
                          ? '安装后插件保持禁用。安装只验证包结构、兼容性和权限声明，不会审计远端代码；请确认来源可信。启用时仍需再次审阅风险并明确授权权限。'
                          : 'The plugin stays disabled after installation. Package structure, compatibility, and declared permissions are checked, but remote code is not audited. Confirm the source is trusted. Enabling later requires a separate risk and permission review.',
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                    if (inspection
                        .manifest
                        .permissions
                        .grantKeys
                        .isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(isZh ? '请求权限：' : 'Requested permissions:'),
                      for (final permission
                          in inspection.manifest.permissions.grantKeys)
                        Text('• $permission'),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(isZh ? '取消' : 'Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(isZh ? '安装（保持禁用）' : 'Install disabled'),
                ),
              ],
            ),
          ) ??
          false;
      if (!accepted || !mounted) return;
      await manager.installPackage(Uint8List.fromList(bytes));
      if (mounted) {
        showToast(
          context,
          isZh ? '插件已安装，保持禁用' : 'Plugin installed and remains disabled',
          type: ToastType.success,
        );
      }
    } catch (error) {
      if (mounted) showToast(context, error, type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busyModuleId = null);
    }
  }

  Widget _moduleCard(
    PluginMarketModule module,
    PluginRepositoryCatalog catalog,
  ) {
    final colors = Theme.of(context).colorScheme;
    final installed = _manager?.plugin(module.id);
    final compatible = module.compatibleWith(updater.currentVersion);
    final newerThanInstalled =
        installed == null ||
        PluginVersion.parse(module.version)
                .compareTo(PluginVersion.parse(installed.manifest.version)) >
            0;
    final busy = _busyModuleId == module.id;
    final progress = _downloadTotal != null && _downloadTotal! > 0
        ? (_downloadedBytes / _downloadTotal!).clamp(0.0, 1.0)
        : null;
    final authorSource = PluginRepositorySource(module.sourceRepo.toString());
    return AppCard(
      key: ValueKey('market_module_${module.id}_${catalog.source.key}'),
      style: 'theme',
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final compact = constraints.maxWidth < 480 * scale;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: AppIcon(
                      Icons.extension_outlined,
                      color: colors.onPrimaryContainer,
                      size: 25,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          module.name,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'v${module.version} · ${module.id}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          _zh ? '作者：${module.author}' : 'By ${module.author}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (module.summary.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(module.summary),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: [
                  _tag(
                    _zh ? '许可证 ${module.license}' : 'License ${module.license}',
                  ),
                  _tag('API ${module.apiVersion}'),
                  _tag(module.appVersion),
                  for (final tag in module.tags) _tag(tag),
                  if (!compatible)
                    _tag(_zh ? '不兼容' : 'Incompatible', color: colors.error),
                  if (installed != null)
                    _tag(
                      _zh
                          ? '已安装 v${installed.manifest.version}'
                          : 'Installed v${installed.manifest.version}',
                      color: colors.tertiary,
                    ),
                ],
              ),
              if (_isGithub(authorSource)) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: OutlinedButton.icon(
                    onPressed: busy || _busyModuleId != null
                        ? null
                        : () => _editToken(authorSource),
                    icon: const AppIcon(Icons.key_outlined),
                    label: Text(_zh ? '源码仓库访问令牌' : 'Source repository token'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (busy) ...[
                Semantics(
                  liveRegion: true,
                  label: _zh ? '正在下载插件包' : 'Downloading plugin package',
                  child: LinearProgressIndicator(value: progress),
                ),
                const SizedBox(height: 6),
                Text(
                  _downloadTotal == null
                      ? (_zh ? '正在下载…' : 'Downloading…')
                      : '${(_downloadedBytes / 1048576).toStringAsFixed(1)} / ${(_downloadTotal! / 1048576).toStringAsFixed(1)} MiB',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: SizedBox(
                  width: compact ? double.infinity : null,
                  child: FilledButton.icon(
                    onPressed:
                        busy ||
                            _busyModuleId != null ||
                            !compatible ||
                            !newerThanInstalled
                        ? null
                        : () => _install(module, catalog),
                    icon: AppIcon(
                      busy
                          ? Icons.downloading_outlined
                          : installed == null
                          ? Icons.download_outlined
                          : Icons.system_update_alt_outlined,
                    ),
                    label: Text(
                      busy
                          ? (_zh ? '下载中' : 'Downloading')
                          : installed == null
                          ? (_zh ? '下载并安装' : 'Download & install')
                          : newerThanInstalled
                          ? (_zh ? '安装较新版本' : 'Install newer version')
                          : (_zh ? '已是最新版本' : 'Up to date'),
                    ),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 44),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _tag(String label, {Color? color}) {
    final colors = Theme.of(context).colorScheme;
    final tint = color ?? colors.secondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: tint.withValues(alpha: 0.24)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: tint),
      ),
    );
  }

  Widget _sourceFilters() {
    final counts = <String, int>{
      for (final source in _preferences.sources)
        source.key: _catalogs[source.key]?.modules.length ?? 0,
    };
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ChoiceChip(
          label: Text(_zh ? '全部来源' : 'All sources'),
          selected: _selectedSourceKey == null,
          onSelected: (_) => setState(() => _selectedSourceKey = null),
        ),
        for (final source in _preferences.sources)
          ChoiceChip(
            label: Text(
              '${_sourceLabel(source)} · ${counts[source.key]}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            selected: _selectedSourceKey == source.key,
            onSelected: (_) => setState(() => _selectedSourceKey = source.key),
          ),
      ],
    );
  }

  Widget _sourceStatus() {
    final sources = _selectedSourceKey == null
        ? _preferences.sources
        : _preferences.sources
              .where((source) => source.key == _selectedSourceKey)
              .toList();
    final failed = sources
        .where((source) => _errors.containsKey(source.key))
        .toList();
    if (failed.isEmpty && _errors['preferences'] == null) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _zh ? '部分软件源读取失败' : 'Some repositories could not be loaded',
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(color: colors.onErrorContainer),
          ),
          for (final source in failed)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                '${_sourceLabel(source)}: ${_errors[source.key]}',
                style: TextStyle(color: colors.onErrorContainer),
              ),
            ),
          if (_errors['preferences'] case final error?)
            Text(error, style: TextStyle(color: colors.onErrorContainer)),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: _refreshingAll ? null : _refreshAll,
              icon: const AppIcon(Icons.refresh),
              label: Text(_zh ? '重试' : 'Retry'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyState() {
    final selectedSourceKey = _selectedSourceKey;
    final displayedCatalogs = selectedSourceKey == null
        ? _catalogs.values.toList()
        : [?_catalogs[selectedSourceKey]];
    final onlyEmptyCatalogs =
        displayedCatalogs.isNotEmpty &&
        displayedCatalogs.every((catalog) => catalog.modules.isEmpty);
    final isZh = _zh;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 44, horizontal: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(
            Icons.storefront_outlined,
            size: 48,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 14),
          Text(
            onlyEmptyCatalogs && _query.isEmpty
                ? (isZh
                      ? '此软件源暂未发布插件'
                      : 'No plugins published in this repository yet')
                : (isZh ? '没有匹配的插件' : 'No matching plugins'),
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            onlyEmptyCatalogs && _query.isEmpty
                ? (isZh
                      ? '软件源已成功解析，插件登记后会显示在这里。'
                      : 'The repository loaded successfully. Plugins will appear here when maintainers publish entries.')
                : (isZh
                      ? '试试其他关键词，或切换软件源。'
                      : 'Try another search term or select a different source.'),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _header() {
    final colors = Theme.of(context).colorScheme;
    final selectedSources = _selectedSourceKey == null
        ? _preferences.sources
        : _preferences.sources
              .where((source) => source.key == _selectedSourceKey)
              .toList();
    final catalog = selectedSources
        .map((source) => _catalogs[source.key])
        .whereType<PluginRepositoryCatalog>()
        .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          style: 'theme',
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: AppIcon(
                      Icons.storefront_outlined,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          catalog?.name ??
                              (_zh ? '插件市场' : 'Plugin marketplace'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          catalog?.description ??
                              (_zh
                                  ? '浏览软件源、检查兼容性，再下载插件包。'
                                  : 'Browse repositories and download compatible plugin packages.'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              AppSearchField(
                fieldKey: const ValueKey('plugin_market_search'),
                controller: _searchController,
                focusNode: _searchFocus,
                hint: _zh
                    ? '搜索名称、说明、标签或作者'
                    : 'Search name, description, tags, or author',
                clearLabel: _zh ? '清除插件搜索' : 'Clear plugin search',
                onChanged: (value) => setState(() => _query = value),
                onClear: () {
                  _searchController.clear();
                  setState(() => _query = '');
                  _searchFocus.requestFocus();
                },
              ),
              const SizedBox(height: 12),
              _sourceFilters(),
              _sourceStatus(),
            ],
          ),
        ),
        if (catalog?.fromCache == true && catalog?.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _zh
                  ? '正在显示缓存目录；刷新失败：${catalog!.error}'
                  : 'Showing the cached catalog; refresh failed: ${catalog!.error}',
              style: TextStyle(color: colors.error),
            ),
          ),
      ],
    );
  }

  Widget _topBar(bool compact) {
    final isZh = _zh;
    final title = Text(isZh ? '插件市场' : 'Plugin marketplace');
    final refresh = IconButton(
      tooltip: _loadingSources
          ? (isZh ? '正在读取软件源' : 'Loading repositories')
          : (isZh ? '刷新软件源' : 'Refresh repositories'),
      onPressed: _loadingSources ? null : _refreshAll,
      icon: _loadingSources
          ? PolygonMorphLoader(
              key: const ValueKey('plugin_market_loading'),
              size: 20,
              semanticsLabel: isZh ? '正在读取软件源' : 'Loading repositories',
            )
          : const AppIcon(Icons.refresh),
    );
    final sources = IconButton(
      tooltip: isZh ? '管理软件源' : 'Manage repositories',
      onPressed: _manageSources,
      icon: const AppIcon(Icons.tune),
    );
    if (compact) {
      return MobileSubPageTopBar(title: title, actions: [refresh, sources]);
    }
    return GlassTopBar(
      title: Row(
        children: [
          BackButton(onPressed: () => Navigator.of(context).maybePop()),
          const SizedBox(width: 4),
          Expanded(child: title),
        ],
      ),
      actions: [refresh, sources],
    );
  }

  @override
  Widget build(BuildContext context) {
    final navPlacement = MobileNavPlacementScope.of(context);
    return AnimatedBuilder(
      animation: _preferences,
      builder: (context, _) {
        final modules = _visibleModules;
        final page = Scaffold(
          backgroundColor: Colors.transparent,
          body: AppTopBarLayout(
            builder: (context, compact) => ImmersiveTopBar(
              bar: _topBar(compact),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: CustomScrollView(
                    key: const ValueKey('plugin_market_scroll'),
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          isMobilePlatform ? 12 : 20,
                          (compact
                                  ? ImmersiveTopBar.insetOf(context)
                                  : GlassTopBar.extentOf(context)) +
                              6,
                          isMobilePlatform ? 12 : 20,
                          12,
                        ),
                        sliver: SliverToBoxAdapter(child: _header()),
                      ),
                      if (modules.isEmpty && !_loadingSources)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: _emptyState(),
                        )
                      else if (modules.isNotEmpty)
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            isMobilePlatform ? 12 : 20,
                            0,
                            isMobilePlatform ? 12 : 20,
                            isMobilePlatform &&
                                    navPlacement == MobileNavPlacement.bottom
                                ? mobileNavClearanceOf(context) + 18
                                : 22,
                          ),
                          sliver: SliverList.builder(
                            itemCount: modules.length,
                            itemBuilder: (context, index) {
                              final item = modules[index];
                              return _moduleCard(item.module, item.catalog);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        return withWallpaper(
          context,
          isMobilePlatform ? page : WindowChrome(child: page),
        );
      },
    );
  }
}
