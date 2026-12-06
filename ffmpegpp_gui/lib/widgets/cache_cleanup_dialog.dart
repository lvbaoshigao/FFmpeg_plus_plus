import 'package:material_ui/material_ui.dart';

import '../services/cache_cleanup.dart';
import 'app_alert_dialog.dart';

/// One scrollable surface for choosing, confirming and reviewing cleanup.
class CacheCleanupDialog extends StatefulWidget {
  const CacheCleanupDialog({
    super.key,
    required this.isZh,
    required this.onCleanup,
  });

  final bool isZh;
  final Future<CacheCleanupResult> Function(CacheCleanupScope scope) onCleanup;

  @override
  State<CacheCleanupDialog> createState() => _CacheCleanupDialogState();
}

class _CacheCleanupDialogState extends State<CacheCleanupDialog> {
  bool _confirmAssets = false;
  bool _busy = false;
  CacheCleanupScope? _scope;
  CacheCleanupResult? _result;

  Future<void> _run(CacheCleanupScope scope) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _scope = scope;
      _result = null;
    });
    CacheCleanupResult result;
    try {
      result = await widget.onCleanup(scope);
    } catch (_) {
      result = const CacheCleanupResult(failedOperations: 1);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final zh = widget.isZh;
    final scheme = Theme.of(context).colorScheme;
    final result = _result;
    final String title;
    final Widget content;
    final List<Widget> actions;
    if (_busy) {
      title = zh ? '正在清理' : 'Cleaning up';
      content = Semantics(
        liveRegion: true,
        child: Text(
          zh ? '正在检查并清理文件，请稍候…' : 'Checking and removing files. Please wait…',
        ),
      );
      actions = [
        TextButton(onPressed: null, child: Text(zh ? '请稍候' : 'Please wait')),
      ];
    } else if (result != null) {
      title = result.hasFailures
          ? (result.didRemoveAnything
                ? (zh ? '部分清理完成' : 'Partially cleaned')
                : (zh ? '未能完成清理' : 'Cleanup could not finish'))
          : result.didRemoveAnything
          ? (zh ? '清理完成' : 'Cleanup complete')
          : (zh ? '没有可清理的文件' : 'No removable files');
      content = Column(
        key: const ValueKey('cache-cleanup-result'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            zh
                ? '已删除 ${result.deletedFiles} 个文件，释放 ${formatCacheBytes(result.freedBytes)} 磁盘空间。'
                : 'Deleted ${result.deletedFiles} files and freed ${formatCacheBytes(result.freedBytes)} on disk.',
          ),
          if (result.memoryBytes > 0) ...[
            const SizedBox(height: 8),
            Text(
              zh
                  ? '已释放 ${formatCacheBytes(result.memoryBytes)} 图片内存缓存。'
                  : 'Released ${formatCacheBytes(result.memoryBytes)} of image memory cache.',
            ),
          ],
          if (result.retainedFiles > 0) ...[
            const SizedBox(height: 12),
            Text(
              zh
                  ? '保留 ${result.retainedFiles} 个仍被项目或队列引用、正在导入或刚生成的文件，避免影响使用。移除相关项目与队列记录后可再次清理。'
                  : 'Kept ${result.retainedFiles} files used by projects or queue entries, being imported, or just generated. Remove the relevant project and queue entries before cleaning again.',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ],
          if (result.hasFailures) ...[
            const SizedBox(height: 12),
            Text(
              zh
                  ? '${result.failedOperations} 项清理或后续更新未完成。请稍后重试；未删除的文件不会计入已释放空间。'
                  : '${result.failedOperations} cleanup operations or follow-up updates failed. Please retry later. Failed deletions are not counted as freed space.',
              style: TextStyle(color: scheme.error),
            ),
          ],
          if (_scope == CacheCleanupScope.importedAssets &&
              result.deletedFiles > 0) ...[
            const SizedBox(height: 12),
            Text(
              zh
                  ? '已加载的字体内存将在重启应用后释放。'
                  : 'Loaded font memory is released after restarting the app.',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      );
      actions = [
        if (result.hasFailures)
          TextButton(
            key: const ValueKey('cache-cleanup-retry'),
            onPressed: () => _run(_scope!),
            child: Text(zh ? '重试' : 'Retry'),
          ),
        FilledButton(
          key: const ValueKey('cache-cleanup-close'),
          onPressed: () => Navigator.pop(context),
          child: Text(zh ? '完成' : 'Done'),
        ),
      ];
    } else if (_confirmAssets) {
      title = zh ? '移除已导入的图片和字体？' : 'Remove imported images and fonts?';
      content = Text(
        zh
            ? '将删除应用内导入的背景图片和字体文件，正在使用的素材会恢复默认。以后需要重新导入，已加载的字体内存将在重启后释放。项目原文件与其他设置不受影响。'
            : 'Delete background images and font files imported into the app. Active imports return to defaults and must be imported again later. Loaded font memory is released after restart. Original project files and other settings are kept.',
      );
      actions = [
        TextButton(
          key: const ValueKey('cache-cleanup-cancel-assets'),
          onPressed: () => setState(() => _confirmAssets = false),
          child: Text(zh ? '返回' : 'Back'),
        ),
        AppDialogAction(
          role: AppDialogActionRole.destructive,
          child: FilledButton(
            key: const ValueKey('cache-cleanup-confirm-assets'),
            onPressed: () => _run(CacheCleanupScope.importedAssets),
            child: Text(zh ? '确认移除' : 'Remove imports'),
          ),
        ),
      ];
    } else {
      title = zh ? '清理存储空间' : 'Clean up storage';
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            zh ? '选择要清理的内容。清理缓存会保留导入的图片与字体。' : 'Choose what to remove. Cache cleanup keeps your imported images and fonts.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          _CleanupChoice(
            key: const ValueKey('cache-cleanup-caches'),
            icon: Icons.cleaning_services_outlined,
            title: zh ? '清理缓存' : 'Clear cache',
            description: zh ? '缩略图、帧预览、闲置的媒体导入副本和图片内存缓存。仍被项目或队列引用的文件会保留。' : 'Thumbnails, frame previews, unused media import copies and image memory cache. Files used by projects or the queue are kept.',
            onTap: () => _run(CacheCleanupScope.caches),
          ),
          const SizedBox(height: 10),
          _CleanupChoice(
            key: const ValueKey('cache-cleanup-assets'),
            icon: Icons.image_outlined,
            title: zh ? '移除已导入素材' : 'Remove imported assets',
            description: zh
                ? '背景图片与字体文件，需要重新导入。'
                : 'Background images and fonts. These must be imported again.',
            onTap: () => setState(() => _confirmAssets = true),
          ),
        ],
      );
      actions = [
        AppDialogAction(
          role: AppDialogActionRole.cancel,
          child: TextButton(
            key: const ValueKey('cache-cleanup-cancel'),
            onPressed: () => Navigator.pop(context),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
        ),
      ];
    }
    return PopScope(
      canPop: !_busy,
      child: AppAlertDialog(
        key: const ValueKey('cache-cleanup-dialog'),
        scrollable: true,
        constraints: const BoxConstraints(maxWidth: 460),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        title: Text(title),
        content: result == null
            ? content
            : Semantics(liveRegion: true, child: content),
        actions: actions,
      ),
    );
  }
}

class _CleanupChoice extends StatelessWidget {
  const _CleanupChoice({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withAlpha(120)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 22, color: scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String formatCacheBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index++;
  }
  return '${value.toStringAsFixed(index == 0 ? 0 : 1)} ${units[index]}';
}
