import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../theme/app_control_size.dart';
import '../theme/app_control_style.dart';
import '../theme/app_strings.dart';
import '../widgets/adaptive_top_bar.dart';
import '../widgets/app_alert_dialog.dart';
import '../widgets/app_card.dart';
import '../widgets/app_icon.dart';
import '../widgets/glass_panel.dart';
import '../widgets/mobile_glass_pill.dart';
import '../widgets/mobile_top_bar.dart';
import '../widgets/wallpaper_background.dart';
import '../widgets/window_chrome.dart';

/// Read-only compatibility view. The caller owns conversion and persistence.
///
/// Returns an explicit conversion choice; viewing never changes [graph].
class LegacyPipelineConversionResult {
  const LegacyPipelineConversionResult({
    required this.convert,
    this.keepOriginal = true,
  });

  static const cancelled = LegacyPipelineConversionResult(convert: false);

  final bool convert;
  final bool keepOriginal;
}

class LegacyPipelinePreviewPage extends StatefulWidget {
  const LegacyPipelinePreviewPage({
    super.key,
    required this.graph,
    required this.name,
    this.description = '',
    this.showKeepOriginal = true,
  });

  final PipelineGraph graph;
  final String name;
  final String description;

  /// Whether this flow owns a persisted legacy entry that can be kept/deleted.
  final bool showKeepOriginal;

  @override
  State<LegacyPipelinePreviewPage> createState() =>
      _LegacyPipelinePreviewPageState();
}

class _LegacyPipelinePreviewPageState extends State<LegacyPipelinePreviewPage> {
  int _tabIndex = 0;

  String _nodeLabel(PipelineNode node, bool zh) {
    final customName = node.params['node_name'];
    final label = node.isGate
        ? (node.gate?.symbol(zh) ?? node.gateType!)
        : (zh ? node.label : node.labelEn);
    return customName is String && customName.trim().isNotEmpty
        ? '$customName · $label'
        : label;
  }

  Future<void> _requestConversion(bool zh) async {
    var keepOriginal = widget.showKeepOriginal;
    final decision = await showDialog<LegacyPipelineConversionResult>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AppAlertDialog(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: MediaQuery.sizeOf(dialogContext).height * .88,
          ),
          icon: AppIcon(Icons.auto_awesome, size: 22),
          title: Text(zh ? '转换为新版' : 'Convert to new format'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                zh
                    ? '将旧版配置载入新版编辑器。原文件默认保留。'
                    : 'Load this legacy configuration in the new editor. The original is kept by default.',
              ),
              if (widget.showKeepOriginal) ...[
                const SizedBox(height: 8),
                CheckboxListTile(
                  key: const ValueKey('legacy-convert-keep-original'),
                  value: keepOriginal,
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(zh ? '保留原文件' : 'Keep original file'),
                  onChanged: (value) =>
                      setDialogState(() => keepOriginal = value ?? false),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton.icon(
              key: const ValueKey('legacy-convert-confirm'),
              onPressed: () => Navigator.pop(
                dialogContext,
                LegacyPipelineConversionResult(
                  convert: true,
                  keepOriginal: keepOriginal,
                ),
              ),
              icon: AppIcon(Icons.auto_awesome, size: 18),
              label: Text(zh ? '转换' : 'Convert'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || decision?.convert != true) return;
    Navigator.pop(context, decision);
  }

  @override
  Widget build(BuildContext context) {
    final config = context.watch<AppState>().config;
    final zh = AppStrings.of(config.language).isZh;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final nodesById = {for (final node in widget.graph.nodes) node.id: node};

    String endpoint(String id) {
      final node = nodesById[id];
      return node == null ? id : '${_nodeLabel(node, zh)} ($id)';
    }

    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(Icons.history, size: 19, color: scheme.primary),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            widget.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );

    final content = LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.clamp(0.0, 1100.0).toDouble();
        return SizedBox(
          width: width,
          height: constraints.maxHeight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SummaryViewport(
                maxHeight: constraints.maxHeight < 200
                    ? 0
                    : (constraints.maxHeight * .36)
                          .clamp(32.0, 300.0)
                          .toDouble(),
                child: _SummaryCard(
                  cardStyle: config.cardStyle,
                  name: widget.name,
                  description: widget.description,
                  graph: widget.graph,
                  zh: zh,
                ),
              ),
              _LegacyTabSelector(
                cardStyle: config.cardStyle,
                selectedIndex: _tabIndex,
                zh: zh,
                counts: [
                  widget.graph.nodes.length,
                  widget.graph.connections.length,
                  widget.graph.logicBlocks.length,
                ],
                onSelected: (index) => setState(() => _tabIndex = index),
              ),
              Expanded(
                child: IndexedStack(
                  index: _tabIndex,
                  children: [
                    _PreviewList(
                      count: widget.graph.nodes.length,
                      emptyLabel: zh ? '没有节点' : 'No nodes',
                      itemBuilder: (context, index) {
                        final node = widget.graph.nodes[index];
                        return _PreviewCard(
                          style: config.cardStyle,
                          icon: node.isGate ? Icons.account_tree : Icons.tune,
                          title: '${index + 1}. ${_nodeLabel(node, zh)}',
                          details: [
                            'ID: ${node.id}',
                            '${zh ? '类型' : 'Type'}: ${node.type.name}',
                            if (node.gateType != null)
                              '${zh ? '逻辑门' : 'Logic gate'}: ${node.gateType}',
                            if (node.unknownTypeId != null)
                              '${zh ? '原始类型 ID' : 'Original type ID'}: ${node.unknownTypeId}',
                          ],
                          params: node.params,
                          zh: zh,
                        );
                      },
                    ),
                    _PreviewList(
                      count: widget.graph.connections.length,
                      emptyLabel: zh ? '没有连线' : 'No connections',
                      itemBuilder: (context, index) {
                        final connection = widget.graph.connections[index];
                        final kind = switch (connection.kind) {
                          'data' => zh ? '媒体数据流' : 'Media data flow',
                          'control' => zh ? '逻辑控制流' : 'Logic control flow',
                          _ => connection.kind,
                        };
                        return _PreviewCard(
                          style: config.cardStyle,
                          icon: Icons.account_tree_outlined,
                          title: '${index + 1}. $kind',
                          details: [
                            'ID: ${connection.id}',
                            '${zh ? '起点' : 'From'}: ${endpoint(connection.fromNodeId)}',
                            '${zh ? '终点' : 'To'}: ${endpoint(connection.toNodeId)}',
                            '${zh ? '连线类型' : 'Connection kind'}: ${connection.kind}',
                          ],
                          zh: zh,
                        );
                      },
                    ),
                    _PreviewList(
                      count: widget.graph.logicBlocks.length,
                      emptyLabel: zh ? '没有逻辑块' : 'No logic blocks',
                      itemBuilder: (context, index) {
                        final block = widget.graph.logicBlocks[index];
                        final label = logicBlockTypeLabel(block.type, zh);
                        return _PreviewCard(
                          style: config.cardStyle,
                          icon: Icons.schema_outlined,
                          title:
                              '${index + 1}. $label${block.name.isEmpty ? '' : ' · ${block.name}'}',
                          details: [
                            'ID: ${block.id}',
                            '${zh ? '类型' : 'Type'}: ${block.type.name}',
                            '${zh ? '包含节点' : 'Child nodes'}: ${block.childNodeIds.isEmpty ? '—' : block.childNodeIds.map(endpoint).join(', ')}',
                          ],
                          params: block.params,
                          zh: zh,
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );

    ButtonStyle footerActionStyle(AppDialogActionRole role) =>
        AppDialogAction.styleOf(context, role).copyWith(
          // Footer actions live in a Wrap, not a full-width dialog column.
          // Bound their intrinsic width/height so large text cannot consume the
          // entire short preview viewport or hide the read-only lists.
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          ),
          minimumSize: const WidgetStatePropertyAll(Size(64, 44)),
          maximumSize: const WidgetStatePropertyAll(Size(360, 52)),
        );

    final topBar = AdaptiveTopBar(
      compactBuilder: (_) => MobileSubPageTopBar(
        title: title,
        onBack: () =>
            Navigator.pop(context, LegacyPipelineConversionResult.cancelled),
      ),
      expandedBuilder: (_) => GlassTopBar(
        title: Row(
          children: [
            IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              icon: const AppIcon(Icons.arrow_back, size: 20),
              onPressed: () => Navigator.pop(
                context,
                LegacyPipelineConversionResult.cancelled,
              ),
            ),
            Expanded(child: title),
          ],
        ),
        actions: [
          IconButton(
            tooltip: zh ? '关闭' : 'Close',
            icon: const AppIcon(Icons.close, size: 19),
            onPressed: () => Navigator.pop(
              context,
              LegacyPipelineConversionResult.cancelled,
            ),
          ),
        ],
      ),
    );

    return withWallpaper(
      context,
      WindowChrome(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Column(
            children: [
              topBar,
              Expanded(child: content),
            ],
          ),
          bottomNavigationBar: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    style: footerActionStyle(AppDialogActionRole.cancel),
                    onPressed: () => Navigator.pop(
                      context,
                      LegacyPipelineConversionResult.cancelled,
                    ),
                    child: Text(zh ? '关闭' : 'Close'),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('legacy-preview-convert'),
                    style: footerActionStyle(AppDialogActionRole.primary),
                    onPressed: () => _requestConversion(zh),
                    icon: AppIcon(
                      Icons.auto_awesome,
                      size: AppControlSize.comfortable.iconSize,
                    ),
                    label: Text(zh ? '转换为新版' : 'Convert to new format'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SummaryViewport extends StatelessWidget {
  const _SummaryViewport({required this.maxHeight, required this.child});

  final double maxHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: maxHeight),
    child: SingleChildScrollView(child: child),
  );
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.cardStyle,
    required this.name,
    required this.description,
    required this.graph,
    required this.zh,
  });

  final String cardStyle;
  final String name;
  final String description;
  final PipelineGraph graph;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return AppCard(
      style: cardStyle,
      radius: 18,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: AppIcon(
                  Icons.history,
                  size: 21,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      zh ? '旧版配置 · 只读预览' : 'Legacy config · Read-only preview',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _StatusBadge(label: zh ? '只读' : 'READ-ONLY'),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            zh
                ? '可查看节点、连线和逻辑参数。转换为新版后可编辑，原配置保持不变。'
                : 'Browse nodes, connections and logic parameters. Convert to the new format to edit; the original stays unchanged.',
            style: textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(description, style: textTheme.bodyMedium),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _SummaryMetric(
                icon: Icons.account_tree_outlined,
                label: zh ? '节点' : 'Nodes',
                value: graph.nodes.length.toString(),
              ),
              _SummaryMetric(
                icon: Icons.link,
                label: zh ? '连线' : 'Connections',
                value: graph.connections.length.toString(),
              ),
              _SummaryMetric(
                icon: Icons.schema_outlined,
                label: zh ? '逻辑块' : 'Logic blocks',
                value: graph.logicBlocks.length.toString(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(AppControlSize.compact.radius),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: scheme.onSecondaryContainer,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: .4,
        ),
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withAlpha(110),
        borderRadius: BorderRadius.circular(AppControlSize.compact.radius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(icon, size: 15, color: scheme.primary),
          const SizedBox(width: 6),
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(width: 5),
          Text(
            value,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _LegacyTabSelector extends StatelessWidget {
  const _LegacyTabSelector({
    required this.cardStyle,
    required this.selectedIndex,
    required this.counts,
    required this.zh,
    required this.onSelected,
  });

  final String cardStyle;
  final int selectedIndex;
  final List<int> counts;
  final bool zh;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final labels = [
      zh ? '节点 (${counts[0]})' : 'Nodes (${counts[0]})',
      zh ? '连线 (${counts[1]})' : 'Connections (${counts[1]})',
      zh ? '逻辑块 (${counts[2]})' : 'Logic blocks (${counts[2]})',
    ];
    final icons = [
      Icons.account_tree_outlined,
      Icons.link,
      Icons.schema_outlined,
    ];
    final scheme = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final controlHeight = (AppControlSize.regular.height * scale).clamp(
      32.0,
      58.0,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: MobileGlassPill(
        style: cardStyle,
        radius: 18,
        padding: const EdgeInsets.all(3),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final minWidth = 118 * scale * labels.length;
            final contentWidth = width.isFinite
                ? width.clamp(minWidth, double.infinity)
                : minWidth;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: contentWidth,
                height: controlHeight,
                child: Row(
                  children: [
                    for (var i = 0; i < labels.length; i++)
                      Expanded(
                        child: Semantics(
                          button: true,
                          selected: selectedIndex == i,
                          label: labels[i],
                          onTap: () => onSelected(i),
                          child: Material(
                            type: MaterialType.transparency,
                            child: AppControl(
                              selected: selectedIndex == i,
                              borderRadius: BorderRadius.circular(15),
                              onTap: () => onSelected(i),
                              child: Container(
                                decoration: BoxDecoration(
                                  border: selectedIndex == i
                                      ? Border.all(
                                          color: scheme.primary.withAlpha(100),
                                        )
                                      : null,
                                  borderRadius: BorderRadius.circular(15),
                                ),
                                alignment: Alignment.center,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    AppIcon(
                                      icons[i],
                                      size: AppControlSize.regular.iconSize,
                                      color: selectedIndex == i
                                          ? scheme.primary
                                          : scheme.outline,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        labels[i],
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: selectedIndex == i
                                              ? scheme.primary
                                              : scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PreviewList extends StatelessWidget {
  const _PreviewList({
    required this.count,
    required this.emptyLabel,
    required this.itemBuilder,
  });

  final int count;
  final String emptyLabel;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) => count == 0
      ? Center(child: Text(emptyLabel))
      : ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          itemCount: count,
          itemBuilder: itemBuilder,
        );
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({
    required this.style,
    required this.icon,
    required this.title,
    required this.details,
    required this.zh,
    this.params,
  });

  final String style;
  final IconData icon;
  final String title;
  final List<String> details;
  final bool zh;
  final Map<String, dynamic>? params;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AppCard(
      style: style,
      radius: 16,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      child: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: AppIcon(
                    icon,
                    size: 19,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AppIcon(
                  Icons.visibility_outlined,
                  size: 16,
                  color: scheme.outline,
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (final detail in details)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text(detail, style: theme.textTheme.bodyMedium),
              ),
            if (params != null) ...[
              const SizedBox(height: 7),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withAlpha(100),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: scheme.outlineVariant.withAlpha(80),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      zh ? '参数（原始值）' : 'Parameters (raw values)',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      const JsonEncoder.withIndent('  ').convert(params),
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
