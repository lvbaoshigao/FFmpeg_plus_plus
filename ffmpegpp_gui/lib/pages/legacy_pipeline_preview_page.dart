import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/app_state.dart';
import '../theme/app_strings.dart';
import '../widgets/app_card.dart';
import '../widgets/app_icon.dart';

/// Read-only compatibility view. The caller owns conversion and persistence.
///
/// Returns true only when conversion is requested; viewing never changes [graph].
class LegacyPipelinePreviewPage extends StatelessWidget {
  const LegacyPipelinePreviewPage({
    super.key,
    required this.graph,
    required this.name,
    this.description = '',
  });

  final PipelineGraph graph;
  final String name;
  final String description;

  String _nodeLabel(PipelineNode node, bool zh) {
    final customName = node.params['node_name'];
    final label = node.isGate
        ? (node.gate?.symbol(zh) ?? node.gateType!)
        : (zh ? node.label : node.labelEn);
    return customName is String && customName.trim().isNotEmpty
        ? '$customName · $label'
        : label;
  }

  @override
  Widget build(BuildContext context) {
    final config = context.watch<AppState>().config;
    final zh = AppStrings.of(config.language).isZh;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final nodesById = {for (final node in graph.nodes) node.id: node};
    String endpoint(String id) {
      final node = nodesById[id];
      return node == null ? id : '${_nodeLabel(node, zh)} ($id)';
    }

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: zh ? '返回' : 'Back',
            icon: const AppIcon(Icons.arrow_back),
            onPressed: () => Navigator.pop(context, false),
          ),
          title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              AppIcon(
                                Icons.history,
                                size: 20,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  zh
                                      ? '旧版配置 · 只读预览'
                                      : 'Legacy config · Read-only preview',
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            zh
                                ? '可查看节点、连线和逻辑参数。转换为新版后可编辑，原配置保持不变。'
                                : 'Browse nodes, connections and logic parameters. Convert to the new format to edit; the original stays unchanged.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          if (description.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              description,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [
                    Tab(text: '${zh ? '节点' : 'Nodes'} (${graph.nodes.length})'),
                    Tab(
                      text:
                          '${zh ? '连线' : 'Connections'} (${graph.connections.length})',
                    ),
                    Tab(
                      text:
                          '${zh ? '逻辑块' : 'Logic blocks'} (${graph.logicBlocks.length})',
                    ),
                  ],
                ),
                Expanded(
                  flex: 3,
                  child: TabBarView(
                    children: [
                      _PreviewList(
                        count: graph.nodes.length,
                        emptyLabel: zh ? '没有节点' : 'No nodes',
                        itemBuilder: (context, index) {
                          final node = graph.nodes[index];
                          return _PreviewCard(
                            style: config.cardStyle,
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
                        count: graph.connections.length,
                        emptyLabel: zh ? '没有连线' : 'No connections',
                        itemBuilder: (context, index) {
                          final connection = graph.connections[index];
                          final kind = switch (connection.kind) {
                            'data' => zh ? '媒体数据流' : 'Media data flow',
                            'control' => zh ? '逻辑控制流' : 'Logic control flow',
                            _ => connection.kind,
                          };
                          return _PreviewCard(
                            style: config.cardStyle,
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
                        count: graph.logicBlocks.length,
                        emptyLabel: zh ? '没有逻辑块' : 'No logic blocks',
                        itemBuilder: (context, index) {
                          final block = graph.logicBlocks[index];
                          final label = logicBlockTypeLabel(block.type, zh);
                          return _PreviewCard(
                            style: config.cardStyle,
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
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 12,
              runSpacing: 8,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(zh ? '关闭' : 'Close'),
                ),
                FilledButton.icon(
                  key: const ValueKey('legacy-preview-convert'),
                  onPressed: () => Navigator.pop(context, true),
                  icon: const AppIcon(Icons.auto_awesome, size: 18),
                  label: Text(zh ? '转换为新版' : 'Convert to new format'),
                ),
              ],
            ),
          ),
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
          padding: const EdgeInsets.all(20),
          itemCount: count,
          itemBuilder: itemBuilder,
        );
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({
    required this.style,
    required this.title,
    required this.details,
    required this.zh,
    this.params,
  });

  final String style;
  final String title;
  final List<String> details;
  final bool zh;
  final Map<String, dynamic>? params;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      style: style,
      radius: 14,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              for (final detail in details)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(detail, style: theme.textTheme.bodyMedium),
                ),
              if (params != null) ...[
                const Divider(height: 24),
                Text(
                  zh ? '参数（原始值）' : 'Parameters (raw values)',
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  const JsonEncoder.withIndent('  ').convert(params),
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
