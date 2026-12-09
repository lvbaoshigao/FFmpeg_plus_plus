import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../plugins/plugin_icon_pack.dart';
import '../providers/app_state.dart';
import 'app_icon.dart';
import 'tabler_icon.dart';

/// Settings content; imports are handled by the shared plugin-management page.
class IconPackSettings extends StatelessWidget {
  const IconPackSettings({super.key, this.onManagePlugins});

  final VoidCallback? onManagePlugins;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final manager = state.plugins;
    final language = state.config.language;
    final isZh = language.toLowerCase().startsWith('zh');
    final options = <PluginIconPackSource>[];
    for (final plugin in manager?.plugins ?? []) {
      if (manager?.isActive(plugin.manifest.id) != true) continue;
      for (final json in plugin.manifest.iconPacks) {
        try {
          options.add(
            PluginIconPackSource(
              pluginId: plugin.manifest.id,
              pack: PluginIconPack.fromJson(json),
              pluginName: plugin.manifest.basicInfo.displayName(
                state.pluginLocale,
              ),
            ),
          );
        } on FormatException {
          // Installation validates declarations; stale metadata stays harmless.
        }
      }
    }
    final registry = PluginIconRegistry.instance;
    return ListenableBuilder(
      listenable: registry,
      builder: (context, child) {
        final requested = state.config.iconPackId;
        final available = options.any((source) => source.id == requested);
        final selected = available ? requested : '';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isZh ? '图标包' : 'Icon pack',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              isZh ? '使用已启用扩展提供的图标，缺少的图标会使用内置样式。' : 'Use icons from enabled extensions. Missing icons use the built-in style.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Semantics(
              label: isZh ? '当前图标预览' : 'Current icon preview',
              child: const Wrap(
                spacing: 20,
                runSpacing: 12,
                children: [
                  TablerIcon(TablerGlyph.settings, size: 26),
                  TablerIcon(TablerGlyph.playerPlay, size: 26),
                  TablerIcon(TablerGlyph.deviceFloppy, size: 26),
                  TablerIcon(TablerGlyph.folderOpen, size: 26),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _choice(
              context,
              state,
              id: '',
              title: isZh ? '内置图标' : 'Built-in icons',
              subtitle: isZh ? '默认 Tabler 图标' : 'Default Tabler icons',
              selected: selected == '',
              leading: const TablerIcon(TablerGlyph.palette, useBuiltin: true),
            ),
            for (final source in options)
              _choice(
                context,
                state,
                id: source.id,
                title: source.pack.displayName(state.pluginLocale),
                subtitle: source.pluginName ?? source.pluginId,
                selected: selected == source.id,
              ),
            if (requested.isNotEmpty && !available)
              Text(
                isZh ? '所选图标包当前不可用，已恢复内置图标。' : 'The selected pack is unavailable. Built-in icons are active.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (registry.failedId != null)
              Text(
                isZh ? '图标包无法加载，已恢复内置图标。' : 'The icon pack could not load. Built-in icons are active.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (registry.loading)
              Text(
                isZh ? '正在加载图标…' : 'Loading icons…',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (onManagePlugins != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: onManagePlugins,
                  icon: const AppIcon(Icons.extension_outlined),
                  label: Text(
                    isZh ? '管理插件 / 导入扩展' : 'Manage plugins / import extensions',
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _choice(
    BuildContext context,
    AppState state, {
    required String id,
    required String title,
    required String subtitle,
    required bool selected,
    Widget? leading,
  }) => Semantics(
    checked: selected,
    inMutuallyExclusiveGroup: true,
    child: ListTile(
      key: ValueKey('icon-pack-choice:$id'),
      contentPadding: EdgeInsets.zero,
      leading: leading ?? const TablerIcon(TablerGlyph.puzzle),
      title: Text(title),
      subtitle: Text(subtitle),
      selected: selected,
      trailing: AppIcon(
        selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
      ),
      onTap: () async {
        try {
          await state.updateConfig((config) => config..iconPackId = id);
        } catch (_) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                state.config.language.startsWith('zh')
                    ? '无法保存图标包选择。'
                    : 'Could not save the icon pack selection.',
              ),
            ),
          );
        }
      },
    ),
  );
}
