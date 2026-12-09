import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/app_platform.dart';
import '../plugins/plugin_contributions.dart';
import '../plugins/plugin_icon_pack.dart';
import '../plugins/plugin_language_pack.dart';
import '../plugins/plugin_manager.dart';
import '../plugins/plugin_manifest.dart';
import '../plugins/plugin_sdk.dart';
import '../plugins/plugin_skill_pack.dart';
import '../providers/app_state.dart';
import '../services/file_picker_gate.dart';
import '../services/wallpaper/wallpaper_import.dart';
import '../theme/app_strings.dart';
import '../widgets/adaptive_top_bar.dart';
import '../widgets/app_alert_dialog.dart';
import '../widgets/app_card.dart';
import '../widgets/app_icon.dart';
import '../widgets/app_slider.dart' show AppCircularProgressIndicator;
import '../widgets/extension_import_panel.dart';
import '../widgets/glass_panel.dart';
import '../widgets/liquid_glass_fallback.dart'
    show cachedGlassBlur, glassTuningOf, themedGlassBase, tunedGlassSigma;
import '../widgets/mobile_glass_pill.dart';
import '../widgets/mobile_nav_scope.dart';
import '../widgets/mobile_ui.dart';
import '../widgets/option_menu_bar.dart';
import '../widgets/plugin_form.dart';
import '../widgets/toast.dart';

import 'plugin_marketplace_page.dart';

/// Experimental plugin management. All executable work is delegated to the
/// manager; this page only collects user consent and displays host-owned UI.
class PluginsPage extends StatefulWidget {
  const PluginsPage({super.key});

  @override
  State<PluginsPage> createState() => _PluginsPageState();
}

// Inset content inherits the parent glass instead of covering it with another
// opaque card. High contrast retains a solid, theme-owned reading surface.
BoxDecoration _pluginInsetDecoration(
  BuildContext context, {
  bool emphasized = false,
}) {
  final colors = Theme.of(context).colorScheme;
  final dark = colors.brightness == Brightness.dark;
  final highContrast = MediaQuery.highContrastOf(context);
  return BoxDecoration(
    color: highContrast
        ? colors.surfaceContainerHigh
        : (emphasized ? colors.primary : colors.onSurface).withValues(
            alpha: emphasized ? (dark ? 0.065 : 0.045) : 0.025,
          ),
    borderRadius: BorderRadius.circular(14),
    border: Border.all(
      color: highContrast
          ? colors.outline
          : (emphasized ? colors.primary : colors.outlineVariant).withValues(
              alpha: emphasized ? 0.2 : 0.4,
            ),
    ),
  );
}

/// Local shell until the shared alert can sample behind its Material surface.
/// Tint belongs inside the filter; the outer dialog must remain transparent.
class _PluginDialog extends StatelessWidget {
  const _PluginDialog({
    required this.title,
    this.content,
    required this.actions,
  });

  final Widget title;
  final Widget? content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final modal = DialogTheme.of(context);
    final media = MediaQuery.of(context);
    final dark = theme.brightness == Brightness.dark;
    final appearance = context
        .select<
          AppState,
          ({
            String effect,
            bool solid,
            bool reduceMotion,
            bool follow,
            double opacity,
            double tone,
            int second,
          })
        >(
          (state) => (
            effect: SurfaceStyle.normalize(state.config.glassEffect),
            solid: state.config.noCardGlass,
            reduceMotion: state.config.disableAnimations,
            follow: state.config.useThemeColor && state.config.glassFollowTheme,
            opacity: state.config.cardOpacity,
            tone: state.config.themeTone,
            second: state.config.useThemeColor ? state.config.themeColor2 : -1,
          ),
        );
    final tuning = glassTuningOf(context);
    final glass =
        !appearance.solid &&
        !media.highContrast &&
        (appearance.effect == SurfaceStyle.liquid ||
            appearance.effect == SurfaceStyle.blur);
    final reduced = media.disableAnimations || appearance.reduceMotion;
    final base = glass
        ? themedGlassBase(
            colors,
            appearance.tone,
            appearance.follow,
            second: appearance.second,
          )
        : (modal.backgroundColor ?? colors.surfaceContainerHigh);
    // Match the shared smoke material's density floor, even over white wallpaper.
    final alpha = !glass
        ? 255
        : reduced
        ? (dark ? 235 : 246)
        : ((dark ? 224 : 240) *
                  appearance.opacity.clamp(0.0, 1.0) *
                  tuning.tintScale)
              .round()
              .clamp(dark ? 220 : 232, dark ? 235 : 246);
    final shape =
        modal.shape ??
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(28));
    final sigma = tunedGlassSigma(12, tuning).clamp(0.0, 8.0);
    return DialogTheme(
      data: modal.copyWith(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      child: AppModalSurface(
        child: BackdropFilter(
          key: const ValueKey('plugin_dialog_backdrop'),
          enabled: glass && !reduced && sigma > 0,
          filter: cachedGlassBlur(sigma),
          child: DecoratedBox(
            key: const ValueKey('plugin_dialog_tint'),
            decoration: ShapeDecoration(
              color: base.withAlpha(alpha),
              shape: shape,
            ),
            // Nested pickers/confirmations must keep their original dialog theme.
            child: DialogTheme(
              data: modal,
              child: Material(
                type: MaterialType.transparency,
                child: SingleChildScrollView(
                  child: SizedBox(
                    width: modal.constraints?.maxWidth ?? 560,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
                          child: Semantics(
                            namesRoute: true,
                            child: DefaultTextStyle(
                              style:
                                  modal.titleTextStyle ??
                                  theme.textTheme.titleLarge!,
                              child: title,
                            ),
                          ),
                        ),
                        if (content != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                            child: DefaultTextStyle(
                              style:
                                  modal.contentTextStyle ??
                                  theme.textTheme.bodyMedium!,
                              child: content!,
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < actions.length; i++) ...[
                                if (i > 0) const SizedBox(height: 8),
                                AppDialogAction(
                                  role: i == actions.length - 1
                                      ? AppDialogActionRole.primary
                                      : AppDialogActionRole.neutral,
                                  child: actions[i],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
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

class _PluginIcon extends StatefulWidget {
  const _PluginIcon({
    required this.manager,
    required this.pluginId,
    required this.iconPath,
    required this.version,
    required this.enabled,
    this.size = 56,
  });

  final PluginManager manager;
  final String pluginId;
  final String? iconPath;
  final String version;
  final bool enabled;
  final double size;

  @override
  State<_PluginIcon> createState() => _PluginIconState();
}

class _PluginIconState extends State<_PluginIcon> {
  Future<Uint8List?>? _iconBytes;

  @override
  void initState() {
    super.initState();
    _loadIcon();
  }

  @override
  void didUpdateWidget(covariant _PluginIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.pluginId != widget.pluginId ||
        oldWidget.version != widget.version ||
        oldWidget.iconPath != widget.iconPath) {
      _loadIcon();
    }
  }

  void _loadIcon() {
    final path = widget.iconPath?.trim();
    _iconBytes = path == null || path.isEmpty
        ? null
        : widget.manager.iconBytes(widget.pluginId);
  }

  Widget _fallback(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AppIcon(
      Icons.extension_outlined,
      size: widget.size * 0.52,
      color: widget.enabled ? colors.primary : colors.onSurfaceVariant,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: widget.enabled
            ? colors.primaryContainer.withValues(alpha: 0.7)
            : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: _iconBytes == null
          ? _fallback(context)
          : FutureBuilder<Uint8List?>(
              future: _iconBytes,
              builder: (context, snapshot) {
                final bytes = snapshot.data;
                if (bytes == null || bytes.isEmpty) return _fallback(context);
                // Compressed plugin icons may be much larger than their tile.
                // Bound decoded pixels while preserving the source aspect ratio.
                final dpr = MediaQuery.devicePixelRatioOf(context);
                final decodeSize =
                    (widget.size * (dpr.isFinite && dpr > 0 ? dpr : 1))
                        .clamp(1.0, 1024.0)
                        .ceil();
                return Image(
                  image: ResizeImage(
                    MemoryImage(bytes),
                    width: decodeSize,
                    height: decodeSize,
                    policy: ResizeImagePolicy.fit,
                  ),
                  width: widget.size,
                  height: widget.size,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stack) => _fallback(context),
                );
              },
            ),
    );
  }
}

class _PluginsPageState extends State<PluginsPage> {
  final _operationBusy = ValueNotifier(false);
  bool get _busy => _operationBusy.value;

  @override
  void dispose() {
    _operationBusy.dispose();
    super.dispose();
  }

  bool get _zh => AppStrings.of(context.read<AppState>().config.language).isZh;
  PluginManager? get _manager => context.read<AppState>().plugins;
  PluginManager get _readyManager =>
      _manager ??
      (throw PluginException(
        _zh ? '插件管理器尚未初始化。' : 'Plugin manager is not initialized.',
      ));

  String _errorMessage(Object error) =>
      PluginException.fromError(error).displayMessage(_language);

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    _operationBusy.value = true;
    setState(() {});
    try {
      await action();
    } catch (error) {
      if (mounted) {
        showToast(context, _errorMessage(error), type: ToastType.error);
      }
    } finally {
      if (mounted) {
        _operationBusy.value = false;
        setState(() {});
      }
    }
  }

  Future<void> _exportSdk() => _run(() async {
    final bytes = await PluginSdk.createArchive();
    if (!mounted) return;
    final saved = await FilePickerGate.run<Uri?>(
      () => FilePicker.saveFile(
        dialogTitle: _zh ? '导出插件开发 SDK' : 'Export plugin SDK',
        fileName: PluginSdk.archiveFileName,
        mimeType: 'application/zip',
        bytes: bytes,
      ),
    );
    if (saved != null && mounted) {
      showToast(
        context,
        _zh ? 'SDK 已导出' : 'SDK exported',
        type: ToastType.success,
      );
    }
  });

  Future<void> _install() => _run(() async {
    final manager = _readyManager;
    final picked = await FilePickerGate.run<PlatformFile?>(
      () => FilePicker.pickFile(
        type: FileType.any,
        dialogTitle: _zh ? '选择插件包' : 'Choose plugin package',
      ),
    );
    if (picked == null || !mounted) return;
    if (!picked.name.toLowerCase().endsWith('.fppplugin')) {
      throw FormatException(
        _zh ? '请选择 .fppplugin 插件包' : 'Choose a .fppplugin package',
      );
    }
    const maxPackageBytes = 16 * 1024 * 1024;
    final reportedSize = picked.lengthSync();
    if (reportedSize != null && reportedSize > maxPackageBytes) {
      throw FormatException(
        _zh ? '插件包大小不能超过 16 MiB。' : 'Plugin package exceeds 16 MiB.',
      );
    }
    // Stream with a hard bound, including Android content URIs without a path.
    // Inspection independently validates ZIP entry and expanded-size quotas.
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in picked.readAsByteStream()) {
      if (buffer.length + chunk.length > maxPackageBytes) {
        throw FormatException(
          _zh ? '插件包大小不能超过 16 MiB。' : 'Plugin package exceeds 16 MiB.',
        );
      }
      buffer.add(chunk);
    }
    final bytes = buffer.takeBytes();
    if (!mounted) return;
    final inspection = await manager.inspectPackage(bytes);
    if (!mounted) return;
    final proceed = await _confirm(
      _zh ? '安装插件预览' : 'Install plugin preview',
      _manifestDetails(
        inspection.manifest,
        extra:
            '${inspection.filePaths.length} files · ${inspection.expandedSize} bytes',
        compact: true,
      ),
      _zh ? '安装（默认禁用）' : 'Install disabled',
    );
    if (!proceed || !mounted) return;
    await _readyManager.installPackage(Uint8List.fromList(bytes));
    if (mounted) {
      showToast(
        context,
        _zh ? '插件已安装，尚未启用' : 'Plugin installed and disabled',
        type: ToastType.success,
      );
    }
  });

  Future<bool> _confirm(String title, Widget content, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AppAlertDialog(
          scrollable: true,
          title: Text(title),
          content: Material(
            type: MaterialType.transparency,
            child: SizedBox(width: 480, child: content),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _enable(InstalledPlugin plugin) => _run(() async {
    final manifest = plugin.manifest;
    final requested = _permissionKeys(manifest);
    final granted = <String>{};
    var trustAcknowledged = false;
    var previewAcknowledged = !manifest.isPreview;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => AppAlertDialog(
          scrollable: true,
          title: Text(_zh ? '启用前请确认风险' : 'Review risks before enabling'),
          content: Material(
            type: MaterialType.transparency,
            child: SizedBox(
              width: 500,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    manifest.displayName(_language),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppIcon(
                          Icons.warning_amber_rounded,
                          color: Theme.of(context).colorScheme.onErrorContainer,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _zh
                                ? '本应用仅校验插件包格式和接口兼容性，不会对插件代码进行安全检测或审计。启用后，其声明的节点可在工作流中运行；请自行核对来源、功能和权限请求，并自行承担使用风险。因不当使用造成的任何后果，开发者不承担责任。'
                                : 'This app validates package format and API compatibility only; it does not security-test or audit plugin code. Enabled plugins can run their declared nodes in workflows. Review the source, behavior, and permissions yourself and accept the risk. Developers are not responsible for consequences of misuse.',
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
                      _zh ? '我已核对插件来源，并确认仍要启用' : 'I have reviewed the source and want to enable this plugin',
                    ),
                    value: trustAcknowledged,
                    onChanged: (value) =>
                        refresh(() => trustAcknowledged = value == true),
                  ),
                  if (manifest.isPreview)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        _zh
                            ? '我了解：这是预览版，可能不稳定'
                            : 'I understand this preview may be unstable',
                      ),
                      value: previewAcknowledged,
                      onChanged: (value) =>
                          refresh(() => previewAcknowledged = value == true),
                    ),
                  const Divider(height: 24),
                  Text(
                    _zh
                        ? '可选权限（未选即拒绝）'
                        : 'Optional permissions (unchecked means denied)',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  if (requested.isEmpty)
                    Text(
                      _zh
                          ? '此插件未请求文件或网络权限。'
                          : 'No file or network permissions requested.',
                    ),
                  for (final permission in requested)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(_permissionLabel(permission)),
                      subtitle: Text(permission),
                      value: granted.contains(permission),
                      onChanged: (value) => refresh(() {
                        value == true
                            ? granted.add(permission)
                            : granted.remove(permission);
                      }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_zh ? '取消' : 'Cancel'),
            ),
            FilledButton.icon(
              onPressed: trustAcknowledged && previewAcknowledged
                  ? () => Navigator.pop(ctx, true)
                  : null,
              icon: const AppIcon(Icons.verified_user_outlined),
              label: Text(_zh ? '确认并启用' : 'Confirm and enable'),
            ),
          ],
        ),
      ),
    );
    if (accepted != true || !mounted) return;
    await _readyManager.setEnabled(
      manifest.id,
      true,
      previewAcknowledged: previewAcknowledged,
      grantedPermissions: granted,
    );
  });

  Set<String> _permissionKeys(PluginManifest manifest) =>
      manifest.permissions.grantKeys;

  String _permissionLabel(String key) => switch (key) {
    'files.read' => _zh ? '读取插件私有数据目录' : 'Read private plugin data',
    'files.write' => _zh ? '写入插件私有数据目录' : 'Write private plugin data',
    _ => _zh ? '访问 ${key.substring(8)}' : 'Access ${key.substring(8)}',
  };

  Future<void> _uninstall(InstalledPlugin plugin) => _run(() async {
    final accepted = await _confirm(
      _zh ? '卸载插件？' : 'Uninstall plugin?',
      Text(
        _zh
            ? '将删除 ${plugin.manifest.displayName(_language)}。现有图中的插件节点会保留，但无法执行。'
            : 'Remove ${plugin.manifest.displayName(_language)}? Existing plugin nodes are retained but cannot execute.',
      ),
      _zh ? '卸载' : 'Uninstall',
    );
    if (accepted && mounted) await _readyManager.uninstall(plugin.manifest.id);
  });

  Future<void> _rollback(InstalledPlugin plugin) => _run(() async {
    if (await _confirm(
          _zh ? '回滚插件？' : 'Roll back plugin?',
          Text(
            _zh ? '恢复上一版本并禁用插件；重新启用时会再次检查权限。' : 'Restore the previous version and disable this plugin; review permissions again before enabling.',
          ),
          _zh ? '回滚' : 'Roll back',
        ) &&
        mounted) {
      await _readyManager.rollback(plugin.manifest.id);
    }
  });

  Future<void> _selfCheck(InstalledPlugin plugin) => _run(() async {
    await _readyManager.selfCheck(plugin.manifest.id);
    if (mounted) {
      showToast(
        context,
        _zh ? '插件元数据自检通过' : 'Plugin metadata verified',
        type: ToastType.success,
      );
    }
  });

  void _assertActive(InstalledPlugin plugin) {
    final current = _readyManager.plugin(plugin.manifest.id);
    if (!_readyManager.featureEnabled ||
        current == null ||
        !current.enabled ||
        current.manifest.version != plugin.manifest.version) {
      throw FormatException(
        _zh ? '插件状态已变化，请重新预览' : 'Plugin state changed; preview again.',
      );
    }
  }

  Future<void> _settings(InstalledPlugin plugin) => _run(() async {
    final manager = _readyManager;
    final definition = plugin.manifest.settings;
    if (definition == null) return;
    var values = Map<String, dynamic>.of(
      manager.readSettings(plugin.manifest.id),
    );
    var saving = false;
    var valid = true;
    var revision = 0;
    String? error;
    void assertInstalled() {
      if (manager.plugin(plugin.manifest.id)?.manifest.version !=
          plugin.manifest.version) {
        throw FormatException(
          _zh ? '插件已变化，请重新打开设置。' : 'Plugin changed; reopen settings.',
        );
      }
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) {
          Future<void> persist({required bool reset}) async {
            refresh(() {
              saving = true;
              error = null;
            });
            try {
              assertInstalled();
              final saved = reset
                  ? await manager.resetSettings(plugin.manifest.id)
                  : await manager.updateSettings(plugin.manifest.id, values);
              if (!dialogContext.mounted) return;
              if (!reset) {
                Navigator.pop(dialogContext);
                return;
              }
              refresh(() {
                values = Map.of(saved);
                revision++;
                valid = true;
              });
            } catch (problem) {
              if (dialogContext.mounted) {
                refresh(() => error = _errorMessage(problem));
              }
            } finally {
              if (dialogContext.mounted) refresh(() => saving = false);
            }
          }

          return PopScope(
            canPop: !saving,
            child: _PluginDialog(
              title: Text(_zh ? '插件设置' : 'Plugin settings'),
              content: SizedBox(
                width: 480,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(plugin.manifest.displayName(_language)),
                    const SizedBox(height: 12),
                    PluginForm(
                      key: ValueKey('plugin_settings_form_$revision'),
                      fields: definition.fields
                          .map((field) => field.toJson())
                          .toList(),
                      values: values,
                      enabled: !saving,
                      language: _language,
                      onChanged: (draft) => values = draft,
                      onValidityChanged: (value) {
                        if (dialogContext.mounted && valid != value) {
                          refresh(() => valid = value);
                        }
                      },
                    ),
                    if (error != null)
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  key: const ValueKey('plugin_settings_reset'),
                  onPressed: saving
                      ? null
                      : () async {
                          if (await _confirm(
                                _zh ? '重置插件设置？' : 'Reset plugin settings?',
                                Text(
                                  _zh ? '恢复并立即保存此插件的默认设置。' : 'Restore and immediately save this plugin’s defaults.',
                                ),
                                _zh ? '重置' : 'Reset',
                              ) &&
                              dialogContext.mounted) {
                            await persist(reset: true);
                          }
                        },
                  child: Text(_zh ? '恢复默认' : 'Reset defaults'),
                ),
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(dialogContext),
                  child: Text(_zh ? '取消' : 'Cancel'),
                ),
                FilledButton(
                  key: const ValueKey('plugin_settings_save'),
                  onPressed: saving || !valid
                      ? null
                      : () => persist(reset: false),
                  child: Text(_zh ? '保存' : 'Save'),
                ),
              ],
            ),
          );
        },
      ),
    );
  });

  Future<void> _importTheme(
    InstalledPlugin plugin,
    Map<String, dynamic> json,
  ) => _run(() async {
    _assertActive(plugin);
    final state = context.read<AppState>();
    final preset = PluginThemePreset.fromJson(json);
    final before = state.config.toJson();
    final changes = preset.preview(state.config);
    final view = View.of(context);
    PreparedWallpaper? wallpaper;
    if (preset.wallpaperPath case final path?) {
      wallpaper = await WallpaperImportService.prepare(
        await _readyManager.readPackageAsset(plugin.manifest.id, path),
        fileName: path,
        maxWidth: view.physicalSize.width.ceil().clamp(1, 8192),
        maxHeight: view.physicalSize.height.ceil().clamp(1, 8192),
      );
      if (!mounted) return;
      _assertActive(plugin);
    }
    final accepted = await _confirm(
      _zh ? '主题导入预览' : 'Preview theme import',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            preset.displayName(state.config.language),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (wallpaper != null) ...[
            LayoutBuilder(
              builder: (previewContext, constraints) {
                final dpr = MediaQuery.devicePixelRatioOf(previewContext);
                final density = dpr.isFinite && dpr > 0 ? dpr : 1.0;
                return Image(
                  image: ResizeImage(
                    MemoryImage(wallpaper!.pngBytes),
                    width: (constraints.maxWidth.clamp(1.0, 480.0) * density)
                        .ceil()
                        .clamp(1, 2048),
                    height: (160 * density).ceil().clamp(1, 1024),
                    policy: ResizeImagePolicy.fit,
                  ),
                  height: 160,
                  fit: BoxFit.contain,
                );
              },
            ),
            const SizedBox(height: 8),
            Text(
              _zh ? '确认后保存宿主壁纸副本；卸载插件不会删除。' : 'Confirmation saves a host-owned wallpaper copy; uninstalling the plugin keeps it.',
            ),
          ],
          if (changes.isEmpty && wallpaper == null)
            Text(
              _zh ? '当前配置已与主题一致。' : 'The theme already matches your settings.',
            ),
          for (final normalization in preset.normalizations)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _zh
                    ? '已按主题预设适配：${normalization.field} → ${normalization.after}'
                    : 'Adapted to the theme preset: ${normalization.field} → ${normalization.after}',
              ),
            ),
          for (final change in changes)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '${change.field}: ${change.before} → ${change.after}',
              ),
            ),
        ],
      ),
      _zh ? '应用主题配置' : 'Apply theme settings',
    );
    if (!accepted || !mounted) return;
    _assertActive(plugin);
    void ensureUnchanged() {
      final current = state.config.toJson();
      final tracked = {
        ...preset.values.keys,
        ...changes.map((change) => change.field),
      };
      if (tracked.any((key) => current[key] != before[key]) ||
          (wallpaper != null &&
              current['background_image'] != before['background_image'])) {
        throw FormatException(
          _zh ? '配置已变化，请重新预览主题。' : 'Settings changed; preview the theme again.',
        );
      }
    }

    ensureUnchanged();
    final backgroundPath = wallpaper == null
        ? null
        : await WallpaperImportService.save(wallpaper);
    if (!mounted) return;
    _assertActive(plugin);
    ensureUnchanged();
    await state.updateConfigAndFlush((config) {
      ensureUnchanged();
      preset.applyTo(config);
      if (backgroundPath != null) config.backgroundImage = backgroundPath;
      return config;
    });
    if (mounted) {
      showToast(
        context,
        _zh ? '主题配置已应用' : 'Theme settings applied',
        type: ToastType.success,
      );
    }
  });

  Future<void> _importAi(
    InstalledPlugin plugin,
    Map<String, dynamic> json,
  ) => _run(() async {
    _assertActive(plugin);
    final state = context.read<AppState>();
    final catalog = PluginAiCatalog.fromJson(json);
    final mergeTargets = <String, String>{};
    final selectedPlan = await showDialog<PluginAiImportPlan>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          PluginAiImportPlan? plan;
          String? error;
          try {
            plan = catalog.preview(state.config, mergeTargets: mergeTargets);
          } on FormatException catch (problem) {
            error = _errorMessage(problem);
          }
          return AppAlertDialog(
            scrollable: true,
            title: Text(_zh ? 'AI 配置导入预览' : 'Preview AI configuration import'),
            content: SizedBox(
              width: 520,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _zh ? '默认新增为禁用配置；不会导入密钥或切换当前供应商。选择现有配置时仅追加缺失模型。' : 'New profiles start disabled. Keys and the active provider stay unchanged. Merging only adds missing models.',
                  ),
                  const SizedBox(height: 12),
                  for (final source in catalog.profiles) ...[
                    Text(source.name),
                    SelectableText(source.apiUrl),
                    const SizedBox(height: 6),
                    OptionMenuBar<String>(
                      key: ValueKey('ai_target_${source.sourceId}'),
                      label: _zh ? '导入方式' : 'Import target',
                      value: mergeTargets[source.sourceId] ?? '',
                      items: [
                        OptionItem(
                          '',
                          _zh ? '新增配置（禁用）' : 'New disabled profile',
                        ),
                        for (final target in state.config.aiProfiles)
                          OptionItem(
                            target.id,
                            '${_zh ? '合并到' : 'Merge into'} ${target.name}',
                          ),
                      ],
                      onChanged: (target) => refresh(() {
                        if (target.isEmpty) {
                          mergeTargets.remove(source.sourceId);
                        } else {
                          mergeTargets[source.sourceId] = target;
                        }
                      }),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (error != null)
                    Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (plan != null) ...[
                    Text(
                      _zh
                          ? '新增 ${plan.newProfileCount} 个配置，合并 ${plan.mergedProfileCount} 个配置，追加 ${plan.addedModelCount} 个模型'
                          : '${plan.newProfileCount} new profiles, ${plan.mergedProfileCount} merged profiles, ${plan.addedModelCount} added models',
                    ),
                    for (final item in plan.items)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '${item.name}: ${item.addedModelIds.take(20).join(', ')}${item.addedModelIds.length > 20 ? ' …' : ''}',
                        ),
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
                onPressed: plan == null ? null : () => Navigator.pop(ctx, plan),
                child: Text(_zh ? '导入' : 'Import'),
              ),
            ],
          );
        },
      ),
    );
    if (selectedPlan == null || !mounted) return;
    _assertActive(plugin);
    await state.updateConfigAndFlush(selectedPlan.applyTo);
    if (mounted) {
      showToast(
        context,
        _zh ? 'AI 配置已导入' : 'AI configuration imported',
        type: ToastType.success,
      );
    }
  });

  Future<void> _importSkills(
    InstalledPlugin plugin,
    Map<String, dynamic> json,
  ) => _run(() async {
    _assertActive(plugin);
    await showSkillPackImport(
      context,
      PluginSkillPack.fromJson(json),
      beforeApply: () => _assertActive(plugin),
    );
  });

  Future<void> _selectPackLanguage(
    InstalledPlugin plugin,
    Map<String, dynamic> json,
  ) => _run(() async {
    _assertActive(plugin);
    final pack = PluginLanguagePack.fromJson(json);
    await context.read<AppState>().updateConfigAndFlush((config) {
      _assertActive(plugin);
      return config..language = pack.locale;
    });
  });

  Future<void> _selectIconPack(
    InstalledPlugin plugin,
    Map<String, dynamic> json,
  ) => _run(() async {
    _assertActive(plugin);
    final pack = PluginIconPack.fromJson(json);
    final accepted = await _confirm(
      _zh ? '应用图标包' : 'Apply icon pack',
      Text(pack.displayName(_language)),
      _zh ? '应用' : 'Apply',
    );
    if (!accepted || !mounted) return;
    final id = '${plugin.manifest.id}/${pack.id}';
    await context.read<AppState>().updateConfigAndFlush((config) {
      _assertActive(plugin);
      return config..iconPackId = id;
    });
    if (PluginIconRegistry.instance.selectedId != id) {
      throw const PluginException(
        'Icon pack could not load; built-in icons are active.',
      );
    }
  });

  String? _pluginAuthor(PluginManifest manifest) {
    final author = manifest.basicInfo.author?.trim();
    return author == null || author.isEmpty ? null : author;
  }

  String get _language => context.read<AppState>().pluginLocale;

  Widget _sectionHeading(String title, IconData icon) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        AppIcon(icon, size: 18, color: colors.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleSmall,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _summaryPanel(String summary) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isMobilePlatform ? 12 : 14),
      key: const ValueKey('plugin_summary_panel'),
      decoration: _pluginInsetDecoration(context, emphasized: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeading(
            _zh ? '插件介绍' : 'About this plugin',
            Icons.info_outline,
          ),
          const SizedBox(height: 8),
          Text(
            summary,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _detailSection({
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: _pluginInsetDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeading(title, icon),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  String _formatNodeName(PluginNodeDefinition node) {
    final name = node.displayName(_language).trim();
    return name.isEmpty ? node.id : name;
  }

  void _showNodeDetails(PluginNodeDefinition node) {
    final description = node.displayDescription(_language).trim();
    showDialog<void>(
      context: context,
      builder: (ctx) => _PluginDialog(
        title: Text(_zh ? '节点信息' : 'Node information'),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _formatNodeName(node),
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              SelectableText(
                node.id,
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                ),
              ),
              if (description.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(description, style: Theme.of(ctx).textTheme.bodyMedium),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Chip(label: Text(node.category)),
                  Chip(
                    label: Text(
                      node.isLogic
                          ? (_zh ? '逻辑节点' : 'Logic node')
                          : (_zh ? '媒体节点' : 'Media node'),
                    ),
                  ),
                  Chip(
                    label: Text('IO ${node.inputCount}/${node.outputCount}'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _nodeInfoRow(
                ctx,
                _zh ? '输入类型' : 'Input types',
                node.inputTypes.join(', '),
              ),
              _nodeInfoRow(ctx, _zh ? '输出类型' : 'Output type', node.outputType),
              _nodeInfoRow(
                ctx,
                _zh ? '输出策略' : 'Output policy',
                node.outputPolicy,
              ),
              _nodeInfoRow(
                ctx,
                _zh ? '模式版本' : 'Schema version',
                '${node.schemaVersion}',
              ),
              if (node.defaultColor case final color?)
                _nodeInfoRow(ctx, _zh ? '默认颜色' : 'Default color', color),
              if (node.fields.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  _zh ? '参数字段' : 'Parameter fields',
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                for (final field in node.fields)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Text(
                      '${field.displayLabel(_language)} · ${field.type} · ${_zh ? '默认' : 'default'}: ${field.defaultValue}',
                    ),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_zh ? '关闭' : 'Close'),
          ),
        ],
      ),
    );
  }

  Widget _nodeInfoRow(BuildContext ctx, String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 112,
          child: Text(label, style: Theme.of(ctx).textTheme.labelMedium),
        ),
        Expanded(child: SelectableText(value)),
      ],
    ),
  );

  Widget _nodeCard(InstalledPlugin plugin, PluginNodeDefinition node) =>
      Selector<AppState, String>(
        selector: (_, state) => state.config.cardStyle,
        builder: (_, cardStyle, _) =>
            _nodeCardWithStyle(plugin, node, cardStyle),
      );

  Widget _nodeCardWithStyle(
    InstalledPlugin plugin,
    PluginNodeDefinition node,
    String cardStyle,
  ) {
    final enabled = plugin.isNodeEnabled(node.id);
    final colors = Theme.of(context).colorScheme;
    final description = node.displayDescription(_language);
    return glass.InheritedGlassSurfaceStyle(
      surfaceStyle: glass.GlassSurfaceStyle.glass,
      child: AppCard(
        key: ValueKey('plugin_node_card_${plugin.manifest.id}_${node.id}'),
        style: cardStyle,
        onTap: _busy ? null : () => _showNodeDetails(node),
        // Keep the node surface on the shared AppCard material selected in Settings.
        radius: 14,
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AppIcon(
                  node.isLogic
                      ? Icons.account_tree_outlined
                      : Icons.hub_outlined,
                  color: colors.primary,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _formatNodeName(node),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        node.id,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: ValueKey(
                    'plugin_node_info_${plugin.manifest.id}_${node.id}',
                  ),
                  tooltip: _zh ? '查看节点信息' : 'View node information',
                  onPressed: _busy ? null : () => _showNodeDetails(node),
                  icon: const AppIcon(Icons.info_outline),
                ),
                const SizedBox(width: 4),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      enabled ? (_zh ? '启用' : 'On') : (_zh ? '禁用' : 'Off'),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    Switch.adaptive(
                      value: enabled,
                      onChanged: _busy
                          ? null
                          : (value) => _setNodeEnabled(plugin, node, value),
                    ),
                  ],
                ),
              ],
            ),
            if (description.isNotEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 30, top: 4),
                child: Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(height: 1.4),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _setNodeEnabled(
    InstalledPlugin plugin,
    PluginNodeDefinition node,
    bool enabled,
  ) => _run(
    () => _readyManager.setNodeEnabled(plugin.manifest.id, node.id, enabled),
  );

  String _contributionName(Map<String, dynamic> json, String fallback) {
    final name = json['name'];
    if (name is String) return name;
    if (name is Map) {
      return (name[_zh ? 'zh' : 'en'] ?? name['en'] ?? name['zh'] ?? fallback)
          .toString();
    }
    return fallback;
  }

  Widget _manifestDetails(
    PluginManifest manifest, {
    String? extra,
    bool includeIdentity = true,
    bool compact = false,
  }) {
    final author = _pluginAuthor(manifest);
    final colors = Theme.of(context).colorScheme;
    final summary = manifest.displaySummary(_language).trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (includeIdentity) ...[
          Text(
            manifest.basicInfo.displayName(_language),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text(manifest.version, style: Theme.of(context).textTheme.bodyMedium),
          if (author != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  AppIcon(
                    Icons.person_outline,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Flexible(child: Text(author)),
                ],
              ),
            ),
          const SizedBox(height: 10),
        ],
        if (summary.isNotEmpty)
          includeIdentity
              ? Text(
                  summary,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(height: 1.45),
                )
              : _summaryPanel(summary),
        const SizedBox(height: 10),
        if (!compact)
          _detailSection(
            title: _zh ? '兼容与资源' : 'Compatibility & resources',
            icon: Icons.tune_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  manifest.id,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Chip(label: Text('API ${manifest.apiVersion}')),
                    Chip(label: Text(manifest.appVersion)),
                    if (manifest.supportedLanguages.isNotEmpty)
                      Chip(
                        label: Text(
                          '${_zh ? '语言' : 'Languages'}: ${manifest.supportedLanguages.join(', ')}',
                        ),
                      ),
                    if (manifest.languagePacks.isNotEmpty)
                      Chip(
                        label: Text(
                          '${manifest.languagePacks.length} ${_zh ? '个语言包' : 'language packs'}',
                        ),
                      ),
                    if (manifest.iconPacks.isNotEmpty)
                      Chip(
                        label: Text(
                          '${manifest.iconPacks.length} ${_zh ? '个图标包' : 'icon packs'}',
                        ),
                      ),
                    if (manifest.skillPacks.isNotEmpty)
                      Chip(
                        label: Text(
                          '${manifest.skillPacks.length} ${_zh ? '个技能包' : 'skill packs'}',
                        ),
                      ),
                    Chip(
                      label: Text(
                        '${manifest.nodes.length} ${_zh ? '个节点' : 'nodes'}',
                      ),
                    ),
                    if (manifest.isPreview)
                      Chip(
                        avatar: const AppIcon(Icons.science_outlined, size: 16),
                        label: Text(_zh ? '预览版' : 'Preview'),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${_zh ? '内存' : 'Memory'}: ${manifest.limits.memoryMb} MiB · ${_zh ? '时间' : 'Time'}: ${manifest.limits.timeMs} ms · Fuel: ${manifest.limits.fuel}',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(height: 1.45),
                ),
                if (manifest.dependencies.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    _zh ? '依赖项' : 'Dependencies',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  for (final dependency in manifest.dependencies)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('${dependency.id} · ${dependency.version}'),
                    ),
                ],
                if (extra != null) ...[
                  const SizedBox(height: 10),
                  Text(extra, style: Theme.of(context).textTheme.bodySmall),
                ],
              ],
            ),
          ),
        if (!compact && _permissionKeys(manifest).isNotEmpty) ...[
          const SizedBox(height: 10),
          _detailSection(
            title: _zh ? '请求的权限' : 'Requested permissions',
            icon: Icons.shield_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final permission in _permissionKeys(manifest))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(_permissionLabel(permission)),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  void _details(InstalledPlugin selected, {bool configureNodes = false}) {
    final manager = _readyManager;
    final pluginId = selected.manifest.id;
    showDialog<void>(
      context: context,
      builder: (ctx) => AnimatedBuilder(
        animation: Listenable.merge([manager, _operationBusy]),
        builder: (ctx, _) {
          final plugin = manager.plugin(pluginId);
          if (plugin == null) {
            return _PluginDialog(
              title: Text(_zh ? '插件已卸载' : 'Plugin is no longer installed'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(_zh ? '关闭' : 'Close'),
                ),
              ],
            );
          }
          final manifest = plugin.manifest;
          final author = _pluginAuthor(manifest);
          return _PluginDialog(
            title: Text(
              configureNodes
                  ? (_zh ? '节点配置' : 'Node configuration')
                  : (_zh ? '插件详情' : 'Plugin details'),
            ),
            content: SizedBox(
              width: 560,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _PluginIcon(
                        manager: _readyManager,
                        pluginId: manifest.id,
                        iconPath: manifest.basicInfo.iconPath,
                        version: manifest.version,
                        enabled: plugin.enabled,
                        size: 56,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              manifest.basicInfo.displayName(_language),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            Text('v${manifest.version}'),
                            if (author != null && author.isNotEmpty)
                              Text(
                                '${_zh ? '作者' : 'By'} $author',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (!configureNodes)
                    _manifestDetails(manifest, includeIdentity: false),
                  if (manifest.nodes.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    _detailSection(
                      title: _zh ? '声明的节点' : 'Declared nodes',
                      icon: Icons.account_tree_outlined,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _zh ? '可逐项控制节点是否可用。更改会保存到插件设置。' : 'Choose which declared nodes are available. Changes are saved with the plugin settings.',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(height: 1.45),
                          ),
                          for (final node in manifest.nodes)
                            _nodeCard(plugin, node),
                        ],
                      ),
                    ),
                  ],
                  if (!configureNodes) ...[
                    const SizedBox(height: 10),
                    _detailSection(
                      title: _zh ? '已授予的权限' : 'Granted permissions',
                      icon: Icons.verified_user_outlined,
                      child: plugin.grantedPermissions.isEmpty
                          ? Text(_zh ? '无' : 'None')
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final permission
                                    in plugin.grantedPermissions)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(_permissionLabel(permission)),
                                  ),
                              ],
                            ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(_zh ? '关闭' : 'Close'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _openMarketplace() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        allowSnapshotting: false,
        builder: (_) => PluginMarketplacePage(
          preferences: context.read<AppState>().pluginMarketPreferences,
        ),
      ),
    );
  }

  List<Widget> _actions() => [
    MobileGlassPillAction(
      color: Theme.of(context).colorScheme.onSurface,
      icon: Icons.storefront_outlined,
      tooltip: _zh ? '插件市场' : 'Plugin marketplace',
      showDisk: false,
      onTap: _busy ? null : _openMarketplace,
    ),
    MobileGlassPillAction(
      color: Theme.of(context).colorScheme.onSurface,
      icon: Icons.file_download_outlined,
      tooltip: _zh ? '导入插件' : 'Import plugin',
      showDisk: false,
      onTap: _busy || _manager == null ? null : _install,
    ),
    MobileGlassPillAction(
      color: Theme.of(context).colorScheme.onSurface,
      icon: Icons.add,
      tooltip: _zh ? '新建插件 · 导出 SDK' : 'New plugin · Export SDK',
      showDisk: false,
      onTap: _busy ? null : _exportSdk,
    ),
  ];

  Widget _card(InstalledPlugin plugin, String style) {
    final manifest = plugin.manifest;
    final colors = Theme.of(context).colorScheme;
    final author = _pluginAuthor(manifest);
    final primaryActionStyle = FilledButton.styleFrom(
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    final secondaryActionStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    final canEnable =
        context.read<AppState>().config.pluginsEnabled &&
        _readyManager.featureEnabled;
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final compact = constraints.maxWidth < 600 * scale;
        final padding = compact ? 14.0 : 18.0;
        final stackActions = constraints.maxWidth < 520 * scale;
        final actionWidth = constraints.maxWidth - padding * 2;
        final menu = IgnorePointer(
          ignoring: _busy,
          child: ScaleMenuButton<String>(
            icon: Icons.more_horiz,
            tooltip: _zh ? '插件操作' : 'Plugin actions',
            items: [
              OptionItem(
                'details',
                _zh ? '详情' : 'Details',
                icon: Icons.info_outline,
              ),
              OptionItem(
                'selfcheck',
                _zh ? '元数据自检' : 'Verify metadata',
                icon: Icons.fact_check_outlined,
              ),
              if (plugin.hasRollback)
                OptionItem(
                  'rollback',
                  _zh ? '回滚上一版本' : 'Roll back',
                  icon: Icons.undo,
                ),
              OptionItem(
                'uninstall',
                _zh ? '卸载' : 'Uninstall',
                icon: Icons.delete_outline,
              ),
            ],
            onSelected: (action) {
              switch (action) {
                case 'details':
                  _details(plugin);
                case 'selfcheck':
                  _selfCheck(plugin);
                case 'rollback':
                  _rollback(plugin);
                case 'uninstall':
                  _uninstall(plugin);
              }
            },
          ),
        );
        final icon = _PluginIcon(
          manager: _readyManager,
          pluginId: manifest.id,
          iconPath: manifest.basicInfo.iconPath,
          version: manifest.version,
          enabled: plugin.enabled,
          size: compact ? 48 : 56,
        );
        final identity = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              manifest.basicInfo.displayName(_language),
              style:
                  (compact
                          ? Theme.of(context).textTheme.titleMedium
                          : Theme.of(context).textTheme.titleLarge)
                      ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              'v${manifest.version}',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _metadataBadge(
                  icon: plugin.enabled
                      ? Icons.check_circle_outline
                      : Icons.pause_circle_outline,
                  label: plugin.enabled
                      ? (_zh ? '已启用' : 'Enabled')
                      : (_zh ? '已禁用' : 'Disabled'),
                  color: plugin.enabled
                      ? colors.primary
                      : colors.onSurfaceVariant,
                ),
                if (manifest.isPreview)
                  _metadataBadge(
                    icon: Icons.science_outlined,
                    label: _zh ? '预览版' : 'Preview',
                  ),
                if (manifest.nodes.isNotEmpty)
                  _metadataBadge(
                    icon: Icons.account_tree_outlined,
                    label: _zh
                        ? '${manifest.nodes.length} 个节点'
                        : '${manifest.nodes.length} nodes',
                  ),
              ],
            ),
            if (author != null) ...[
              const SizedBox(height: 8),
              Text(
                '${_zh ? '作者' : 'By'} $author',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ],
        );
        return AppCard(
          key: ValueKey('plugin_${manifest.id}'),
          style: style,
          margin: EdgeInsets.only(bottom: compact ? 10 : 14),
          padding: EdgeInsets.all(padding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (compact) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [icon, const Spacer(), menu],
                ),
                const SizedBox(height: 12),
                identity,
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    icon,
                    const SizedBox(width: 14),
                    Expanded(child: identity),
                    const SizedBox(width: 8),
                    menu,
                  ],
                ),
              if (manifest.displaySummary(_language).trim().isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  manifest.displaySummary(_language),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(height: 1.45),
                ),
              ],
              if (plugin.lastError != null)
                Container(
                  margin: const EdgeInsets.only(top: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colors.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppIcon(
                        Icons.error_outline,
                        color: colors.onErrorContainer,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          PluginException.fromStoredError(plugin.lastError!)
                              .displayMessage(_language),
                          style: TextStyle(color: colors.onErrorContainer),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children:
                    <Widget>[
                          FilledButton.icon(
                            style: primaryActionStyle,
                            key: ValueKey('plugin_toggle_${manifest.id}'),
                            onPressed: _busy
                                ? null
                                : plugin.enabled
                                ? () => _run(
                                    () => _readyManager.setEnabled(
                                      manifest.id,
                                      false,
                                    ),
                                  )
                                : canEnable
                                ? () => _enable(plugin)
                                : null,
                            icon: AppIcon(
                              plugin.enabled
                                  ? Icons.pause_circle_outline
                                  : Icons.play_arrow,
                            ),
                            label: _actionLabel(
                              plugin.enabled
                                  ? (_zh ? '禁用插件' : 'Disable plugin')
                                  : (_zh ? '启用插件' : 'Enable plugin'),
                            ),
                          ),
                          OutlinedButton.icon(
                            style: secondaryActionStyle,
                            onPressed: _busy ? null : () => _details(plugin),
                            icon: const AppIcon(Icons.info_outline),
                            label: _actionLabel(_zh ? '查看详情' : 'View details'),
                          ),
                          if (manifest.settings != null)
                            OutlinedButton.icon(
                              key: ValueKey('plugin_settings_${manifest.id}'),
                              style: secondaryActionStyle,
                              onPressed: _busy ? null : () => _settings(plugin),
                              icon: const AppIcon(Icons.settings_outlined),
                              label: _actionLabel(
                                _zh ? '插件设置' : 'Plugin settings',
                              ),
                            ),
                          if (manifest.nodes.isNotEmpty)
                            OutlinedButton.icon(
                              style: secondaryActionStyle,
                              onPressed: _busy
                                  ? null
                                  : () =>
                                        _details(plugin, configureNodes: true),
                              icon: const AppIcon(Icons.tune_rounded),
                              label: _actionLabel(
                                _zh ? '节点配置' : 'Configure nodes',
                              ),
                            ),
                          for (final pack in manifest.languagePacks)
                            OutlinedButton.icon(
                              style: secondaryActionStyle,
                              onPressed:
                                  _busy || !_readyManager.isActive(manifest.id)
                                  ? null
                                  : () => _selectPackLanguage(plugin, pack),
                              icon: const AppIcon(Icons.translate),
                              label: _actionLabel(
                                PluginLanguagePack.fromJson(pack).name,
                              ),
                            ),
                          for (final pack in manifest.iconPacks)
                            OutlinedButton.icon(
                              style: secondaryActionStyle,
                              onPressed:
                                  _busy || !_readyManager.isActive(manifest.id)
                                  ? null
                                  : () => _selectIconPack(plugin, pack),
                              icon: const AppIcon(Icons.widgets_outlined),
                              label: _actionLabel(
                                PluginIconPack.fromJson(pack)
                                    .displayName(_language),
                              ),
                            ),
                          for (final pack in manifest.skillPacks)
                            OutlinedButton.icon(
                              style: secondaryActionStyle,
                              onPressed:
                                  _busy || !_readyManager.isActive(manifest.id)
                                  ? null
                                  : () => _importSkills(plugin, pack),
                              icon: const AppIcon(Icons.auto_awesome_outlined),
                              label: _actionLabel(
                                PluginSkillPack.fromJson(pack).name,
                              ),
                            ),
                          for (final theme in manifest.themes)
                            OutlinedButton.icon(
                              style: secondaryActionStyle,
                              onPressed:
                                  _busy ||
                                      !plugin.enabled ||
                                      !_readyManager.featureEnabled
                                  ? null
                                  : () => _importTheme(plugin, theme),
                              icon: const AppIcon(Icons.palette_outlined),
                              label: _actionLabel(
                                _contributionName(
                                  theme,
                                  _zh ? '主题预览' : 'Preview theme',
                                ),
                              ),
                            ),
                          for (final catalog in manifest.aiConfigs)
                            OutlinedButton.icon(
                              style: secondaryActionStyle,
                              onPressed:
                                  _busy ||
                                      !plugin.enabled ||
                                      !_readyManager.featureEnabled
                                  ? null
                                  : () => _importAi(plugin, catalog),
                              icon: const AppIcon(Icons.smart_toy_outlined),
                              label: _actionLabel(
                                _contributionName(
                                  catalog,
                                  _zh ? 'AI 配置预览' : 'Preview AI configuration',
                                ),
                              ),
                            ),
                        ]
                        .map(
                          (action) => SizedBox(
                            width: stackActions ? actionWidth : null,
                            child: action,
                          ),
                        )
                        .toList(),
              ),
              if (manifest.nodes.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 6),
                  leading: AppIcon(
                    Icons.account_tree_outlined,
                    color: colors.primary,
                  ),
                  title: Text(_zh ? '声明的节点' : 'Declared nodes'),
                  subtitle: Text(
                    _zh
                        ? '${manifest.nodes.length} 个节点 · 可逐项启用或禁用'
                        : '${manifest.nodes.length} nodes · manage individually',
                  ),
                  children: [
                    for (final node in manifest.nodes) _nodeCard(plugin, node),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }

  // Contribution names can be long; never hide an action's purpose at large
  // accessibility text sizes. Wrap and let the existing button grow vertically.
  Widget _actionLabel(String label) => Text(label, textAlign: TextAlign.center);

  Widget _metadataBadge({
    required IconData icon,
    required String label,
    Color? color,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final tint = color ?? scheme.secondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(icon, size: 14, color: tint),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              softWrap: true,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: tint),
            ),
          ),
        ],
      ),
    );
  }

  Widget _systemNotice({
    required bool settingsEnabled,
    required bool runtimeReady,
  }) {
    if (settingsEnabled && runtimeReady) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final color = settingsEnabled
        ? colors.tertiaryContainer
        : colors.surfaceContainerHigh;
    final onColor = settingsEnabled
        ? colors.onTertiaryContainer
        : colors.onSurface;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIcon(
            settingsEnabled
                ? Icons.hourglass_top_rounded
                : Icons.toggle_off_outlined,
            color: onColor,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  settingsEnabled
                      ? (_zh ? '节点插件暂不可执行' : 'Node plugins cannot run yet')
                      : (_zh
                            ? '插件系统在设置中处于关闭状态'
                            : 'Plugin system is turned off in Settings'),
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(color: onColor),
                ),
                const SizedBox(height: 3),
                Text(
                  settingsEnabled
                      ? (_zh
                            ? '节点运行服务尚未就绪。语言包、图标包、主题和其他纯配置插件仍可使用。'
                            : 'The node runtime is not ready. Language packs, icon packs, themes and other data-only plugins remain available.')
                      : (_zh
                            ? '如需使用插件，请前往 设置 → 实验性功能，开启“启用插件系统”。'
                            : 'To use plugins, go to Settings → Experimental features and turn on “Enable plugins”.'),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: onColor),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _titleStat({
    required String id,
    required IconData icon,
    required String label,
    required int count,
  }) {
    final colors = Theme.of(context).colorScheme;
    final message = '$label: $count';
    return Tooltip(
      message: message,
      child: Semantics(
        key: ValueKey('plugin_stat_$id'),
        label: message,
        child: ExcludeSemantics(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(icon, size: 13, color: colors.onSurfaceVariant),
                const SizedBox(width: 3),
                Text(
                  '$count',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pageTitle(bool zh, PluginManager? manager) {
    final plugins = manager?.plugins ?? const <InstalledPlugin>[];
    final enabled = plugins.where((plugin) => plugin.enabled).length;
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final showCounts =
            !constraints.hasBoundedWidth || constraints.maxWidth >= 180 * scale;
        return Row(
          key: const ValueKey('plugin_page_title'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                zh ? '插件' : 'Plugins',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (manager != null && showCounts) ...[
              const SizedBox(width: 7),
              _titleStat(
                id: 'installed',
                icon: Icons.extension_outlined,
                label: zh ? '已安装' : 'Installed',
                count: plugins.length,
              ),
              const SizedBox(width: 4),
              _titleStat(
                id: 'enabled',
                icon: Icons.check_circle_outline,
                label: zh ? '已启用' : 'Enabled',
                count: enabled,
              ),
            ],
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final language = context.select<AppState, String>(
      (state) => state.config.language,
    );
    final style = context.select<AppState, String>(
      (state) => state.config.cardStyle,
    );
    final zh = AppStrings.of(language).isZh;
    final navPlacement = MobileNavPlacementScope.of(context);
    final settingsEnabled = context.select<AppState, bool>(
      (state) => state.config.pluginsEnabled,
    );
    final manager = context.select<AppState, PluginManager?>(
      (state) => state.plugins,
    );
    if (manager == null) {
      return Column(
        children: [
          AdaptiveTopBar(
            expandedBuilder: (_) =>
                GlassTopBar(title: _pageTitle(zh, null), actions: _actions()),
            compactBuilder: (_) => MobilePillTopBar(
              title: _pageTitle(zh, null),
              actions: _actions(),
              collapseActions: true,
            ),
          ),
          Expanded(
            child: Center(
              child: Text(
                zh ? '插件管理器尚未初始化' : 'Plugin manager is not initialized.',
              ),
            ),
          ),
        ],
      );
    }
    return AnimatedBuilder(
      animation: manager,
      builder: (context, _) => Column(
        children: [
          AdaptiveTopBar(
            expandedBuilder: (_) => GlassTopBar(
              title: _pageTitle(zh, manager),
              actions: _actions(),
            ),
            compactBuilder: (_) => MobilePillTopBar(
              title: _pageTitle(zh, manager),
              actions: _actions(),
              collapseActions: true,
            ),
          ),
          if (_busy)
            Semantics(
              key: const ValueKey('plugin_operation_status'),
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(
                  children: [
                    const SizedBox.square(
                      dimension: 18,
                      child: AppCircularProgressIndicator(),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        zh ? '正在处理，请稍候…' : 'Processing, please wait…',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1056),
                child: ListView.builder(
                  key: const ValueKey('plugins_list'),
                  addRepaintBoundaries: false,
                  padding: EdgeInsets.fromLTRB(
                    MobileUi.pagePaddingH,
                    isMobilePlatform ? 8 : 12,
                    MobileUi.pagePaddingH,
                    isMobilePlatform &&
                            navPlacement == MobileNavPlacement.bottom
                        ? mobileNavClearanceOf(context) + 16
                        : 16,
                  ),
                  itemCount: manager.plugins.isEmpty
                      ? 2
                      : manager.plugins.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!settingsEnabled)
                            _systemNotice(
                              settingsEnabled: false,
                              runtimeReady:
                                  manager.featureEnabled &&
                                  manager.runtimeAvailable,
                            )
                          else if (!manager.featureEnabled ||
                              !manager.runtimeAvailable)
                            _systemNotice(
                              settingsEnabled: true,
                              runtimeReady: false,
                            ),
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              isMobilePlatform ? 4 : 8,
                              0,
                              isMobilePlatform ? 4 : 8,
                              isMobilePlatform ? 10 : 14,
                            ),
                            child: Text(
                              zh ? '仅启用你信任的插件，并按需管理每个声明节点。' : 'Enable only plugins you trust, and manage each declared node individually.',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                            ),
                          ),
                        ],
                      );
                    }
                    if (manager.plugins.isEmpty) {
                      return Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: isMobilePlatform ? 32 : 48,
                        ),
                        child: Column(
                          children: [
                            AppIcon(
                              Icons.extension_outlined,
                              size: 52,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(height: 14),
                            Text(
                              zh ? '尚未安装插件' : 'No plugins installed',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              zh ? '导入 .fppplugin，或点击新建按钮导出开发 SDK。' : 'Import a .fppplugin package, or export the development SDK to get started.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: _openMarketplace,
                              icon: const AppIcon(Icons.storefront_outlined),
                              label: Text(
                                zh ? '浏览插件市场' : 'Browse plugin marketplace',
                              ),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 44),
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                    return _card(manager.plugins[index - 1], style);
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
