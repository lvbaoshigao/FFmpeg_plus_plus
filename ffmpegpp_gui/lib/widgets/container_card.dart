import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../models/models.dart';
import '../pages/container_detail_page.dart';
import '../pages/pipeline_editor_page.dart';
import '../providers/app_state.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_strings.dart';
import 'app_card.dart';

class ContainerCard extends StatelessWidget {
  final FileContainer container;
  const ContainerCard({super.key, required this.container});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final clr = scheme.onSurface;
    final cardStyle = context.select<AppState, String>(
      (s) => s.config.cardStyle,
    );
    // 细粒度订阅：不 watch 整个 AppState。原先的 context.watch 让每张容器卡在
    // 每次进度心跳/日志通知（~3.3Hz）时全部重建，而紧邻的 video_card 用的是
    // 4 个 context.select —— 两者行为不一致，这里对齐。
    final s = AppStrings.of(
      context.select<AppState, String>((s) => s.config.language),
    );
    // 本卡只展示「总大小 / 已解析数」两个聚合值，用记录作为 select 结果：
    // Dart record 是结构相等，只有这两个数真的变了才重建本卡。
    // 反查走 AppState.videoById（O(1)），替代原先的 O(items × videos) 嵌套扫描。
    final stats = context.select<AppState, ({double totalSize, int parsed})>((
      s,
    ) {
      var sizeSum = 0.0;
      var parsedSum = 0;
      for (final item in container.items) {
        final v = s.videoById(item.fileId);
        if (v == null) continue;
        sizeSum += v.sizeMb;
        if (v.parsed) parsedSum++;
      }
      return (totalSize: sizeSum, parsed: parsedSum);
    });
    final totalSize = stats.totalSize;
    final parsedCount = stats.parsed;
    // 仅供按钮回调使用（read 不建立订阅）
    final state = context.read<AppState>();

    final actions = [
      IconButton(
        constraints: const BoxConstraints(
          minWidth: AppDesignTokens.minimumTouchTarget,
          minHeight: AppDesignTokens.minimumTouchTarget,
        ),
        visualDensity: VisualDensity.standard,
        icon: Icon(Icons.login, size: 20, color: scheme.primary),
        tooltip: s.containerEnter,
        onPressed: () => _enter(context, state),
      ),
      IconButton(
        constraints: const BoxConstraints(
          minWidth: AppDesignTokens.minimumTouchTarget,
          minHeight: AppDesignTokens.minimumTouchTarget,
        ),
        visualDensity: VisualDensity.standard,
        icon: Icon(Icons.edit_outlined, size: 20, color: clr),
        tooltip: s.edit,
        onPressed: parsedCount > 0 ? () => _editPipeline(context, state) : null,
      ),
      IconButton(
        constraints: const BoxConstraints(
          minWidth: AppDesignTokens.minimumTouchTarget,
          minHeight: AppDesignTokens.minimumTouchTarget,
        ),
        visualDensity: VisualDensity.standard,
        icon: const Icon(Icons.play_arrow, size: 20),
        tooltip: s.containerQueueAll,
        onPressed: parsedCount > 0
            ? () => state.addContainerTasks(container.id)
            : null,
      ),
      IconButton(
        constraints: const BoxConstraints(
          minWidth: AppDesignTokens.minimumTouchTarget,
          minHeight: AppDesignTokens.minimumTouchTarget,
        ),
        visualDensity: VisualDensity.standard,
        icon: const Icon(Icons.close, size: 18),
        tooltip: s.remove,
        onPressed: () => state.removeContainer(container.id),
      ),
    ];

    return AppCard(
      style: cardStyle,
      radius: AppDesignTokens.cardRadius,
      margin: const EdgeInsets.only(bottom: AppDesignTokens.spacing8),
      child: Padding(
        padding: const EdgeInsets.all(AppDesignTokens.spacing12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxWidth < 440 ||
                MediaQuery.textScalerOf(context).scale(14) > 21;
            final details = Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SizedBox.square(
                    dimension: 44,
                    child: Icon(
                      Icons.folder_special_outlined,
                      color: scheme.onSurfaceVariant,
                      size: 22,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        container.name,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: clr,
                        ),
                        maxLines: compact ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${container.fileCount} ${s.containerFiles} · '
                        '${formatFileSize(totalSize)} · '
                        '$parsedCount/${container.fileCount} '
                        '${s.isZh ? '已解析' : 'parsed'}',
                        maxLines: compact ? null : 2,
                        overflow: compact
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            );
            if (compact) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  details,
                  const SizedBox(height: 4),
                  Wrap(alignment: WrapAlignment.end, children: actions),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: details),
                ...actions,
              ],
            );
          },
        ),
      ),
    );
  }

  void _enter(BuildContext context, AppState state) {
    Navigator.of(context)
        .push(smoothRoute(ContainerDetailPage(containerId: container.id)));
  }

  void _editPipeline(BuildContext context, AppState state) {
    final files = container.items
        .map((item) => state.videoById(item.fileId))
        .whereType<VideoFile>()
        .toList();
    final firstParsed = files.where((v) => v.parsed).firstOrNull;
    if (firstParsed == null) return;
    final typeCounts = <MediaType, int>{};
    for (final f in files) {
      typeCounts[f.fileMediaType] = (typeCounts[f.fileMediaType] ?? 0) + 1;
    }
    Navigator.of(context).push(
      smoothRoute(
        PipelineEditorPage(
          video: firstParsed,
          initialGraph: container.pipelineGraph,
          containerInfo: (
            name: container.name,
            fileCount: container.fileCount,
            typeCounts: typeCounts,
            fileIds: files.map((f) => f.id).toList(),
          ),
          onSave: (graph) {
            if (!state.containers.any((item) => item.id == container.id)) {
              throw StateError(
                'Cannot save pipeline: the container was removed.',
              );
            }
            state.updateContainerPipeline(container.id, graph);
          },
        ),
      ),
    );
  }
}
