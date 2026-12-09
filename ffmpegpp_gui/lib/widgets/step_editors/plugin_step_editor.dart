import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../plugins/plugin_manifest.dart';
import '../../plugins/plugin_node_catalog.dart';
import '../../providers/app_state.dart';
import '../../theme/app_control_style.dart';
import '../plugin_form.dart';

/// A host-owned form. WASM may describe controls, never construct Widgets.
class PluginStepEditor extends StatefulWidget {
  const PluginStepEditor({
    super.key,
    required this.node,
    required this.isZh,
    required this.onChanged,
    this.fileContext,
    this.loadEditor,
    this.hostEditable,
  });

  /// Detached windows ask the authoritative host to invoke optional metadata.
  final Future<Map<String, dynamic>> Function()? loadEditor;
  final bool? hostEditable;
  final Map<String, dynamic>? fileContext;
  final PipelineNode node;
  final bool isZh;
  final VoidCallback onChanged;
  @override
  State<PluginStepEditor> createState() => _PluginStepEditorState();
}

class _PluginStepEditorState extends State<PluginStepEditor> {
  List<Map<String, dynamic>> _fields = [];
  String _signature = "";
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _configure();
  }

  @override
  void didUpdateWidget(covariant PluginStepEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _configure();
  }

  void _configure() {
    final node = widget.node;
    final feature = context.read<AppState>().config.pluginsEnabled;
    final signature = jsonEncode([
      node.id,
      node.pluginId,
      node.pluginNodeId,
      node.pluginEnvelope['version'],
      PluginNodeCatalog.instance.revision,
      feature,
      widget.fileContext,
      widget.hostEditable,
      context.read<AppState>().pluginLocale,
    ]);
    if (_signature == signature) return;
    _signature = signature;
    final generation = ++_generation;
    _fields =
        node.pluginDisplayDefinition?.fields
            .map((field) => field.toJson())
            .toList() ??
        [];
    if (feature &&
        (widget.hostEditable ?? (node.pluginUnavailableReason == null))) {
      unawaited(_loadOptionalEditor(generation));
    }
  }

  Future<void> _loadOptionalEditor(int generation) async {
    final node = widget.node;
    final definition =
        node.pluginDefinition ??
        (widget.loadEditor != null && widget.hostEditable == true
            ? node.pluginDisplayDefinition
            : null);
    if (definition == null) return;
    try {
      final manager = context.read<AppState>().plugins;
      if (manager == null && widget.loadEditor == null) return;
      final response = widget.loadEditor != null
          ? await widget.loadEditor!()
          : await manager!.invoke(node.pluginId, 'Node_editor_add', {
              'api_version': 1,
              'plugin_id': node.pluginId,
              'node_id': node.pluginNodeId,
              'file_context':
                  widget.fileContext ??
                  const {
                    'schema_version': 1,
                    'phase': 'design',
                    'source': null,
                    'input': null,
                  },
            });
      final raw = response['fields'];
      if (raw is! List || raw.length != definition.fields.length) return;
      final fields = <PluginFieldDefinition>[];
      for (final value in raw) {
        if (value is! Map || !value.keys.every((key) => key is String)) return;
        fields.add(
          PluginFieldDefinition.fromJson(Map<String, dynamic>.from(value)),
        );
      }
      if (fields.map((field) => field.key).toSet().length != fields.length) {
        return;
      }
      // Optional UI metadata can reorder/rename declared controls, but cannot
      // silently expand the manifest parameter schema or weaken its bounds.
      final declared = {
        for (final field in definition.fields) field.key: field,
      };
      for (final field in fields) {
        final original = declared[field.key];
        if (original == null ||
            field.type != original.type ||
            field.defaultValue != original.defaultValue ||
            field.min != original.min ||
            field.max != original.max ||
            !listEquals(field.options, original.options)) {
          return;
        }
      }
      if (!mounted ||
          generation != _generation ||
          !(widget.hostEditable ?? (node.pluginUnavailableReason == null))) {
        return;
      }
      setState(() => _fields = fields.map((field) => field.toJson()).toList());
    } catch (_) {
      // Node_editor_add is optional. Missing export/traps leave manifest fields.
    }
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final enabled = context.select<AppState, bool>(
      (state) => state.config.pluginsEnabled,
    );
    final definition = node.pluginDisplayDefinition;
    final ready =
        widget.loadEditor != null || context.read<AppState>().plugins != null;
    final reason = !enabled
        ? (widget.isZh ? '实验性插件功能已关闭' : 'Experimental plugins are disabled')
        : !ready
        ? (widget.isZh ? '插件服务尚未就绪' : 'Plugin service is not ready')
        : widget.hostEditable == false
        ? (widget.isZh ? '插件未启用或不兼容' : 'Plugin unavailable or incompatible')
        : widget.hostEditable == true
        ? null
        : node.pluginUnavailableReason;
    final rawValues = node.params['values'];
    final values =
        rawValues is Map && rawValues.keys.every((key) => key is String)
        ? Map<String, dynamic>.from(rawValues)
        : <String, dynamic>{};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          definition?.displayName(context.read<AppState>().pluginLocale) ??
              (widget.isZh ? '插件节点' : 'Plugin node'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        if (definition != null &&
            definition
                .displayDescription(context.read<AppState>().pluginLocale)
                .isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            definition.displayDescription(
              context.read<AppState>().pluginLocale,
            ),
          ),
        ],
        const SizedBox(height: 6),
        SelectableText(
          '${node.pluginId}/${node.pluginNodeId}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (reason != null) ...[
          const SizedBox(height: 8),
          Text(
            reason,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          Text(
            widget.isZh ? '节点与原参数会保留，可保存或导出，暂不能执行。' : 'Node data is preserved and can be saved or exported, but cannot run.',
          ),
        ],
        const SizedBox(height: 12),
        PluginForm(
          fields: _fields,
          values: values,
          language: context.watch<AppState>().pluginLocale,
          enabled:
              enabled &&
              ready &&
              (widget.hostEditable ?? (node.pluginCompatibilityIssue == null)),
          onChanged: (next) {
            final live =
                node.pluginDefinition ??
                (widget.loadEditor != null && widget.hostEditable == true
                    ? node.pluginDisplayDefinition
                    : null);
            if (live == null ||
                !enabled ||
                !ready ||
                !(widget.hostEditable ??
                    (node.pluginCompatibilityIssue == null))) {
              return;
            }
            try {
              node.params['values'] = live.validateValues(next);
              widget.onChanged();
            } on FormatException {
              // Imported stale forms must never mutate the executable schema.
            }
          },
        ),
      ],
    );
  }
}

/// Host-owned naming and color controls shared by all node property surfaces.
class NodeCustomizationFooter extends StatelessWidget {
  const NodeCustomizationFooter({
    super.key,
    required this.node,
    required this.isZh,
    required this.onChanged,
  });
  final PipelineNode node;
  final bool isZh;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final nodeName = node.params['node_name'] as String? ?? '';
    final nodeColorVal = node.params['node_color'] as int?;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withAlpha(40),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isZh ? '自定义' : 'Custom',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: cs.outline,
              ),
            ),
            const SizedBox(height: 6),
            TextFormField(
              key: ValueKey('${node.id}_node_name'),
              initialValue: nodeName,
              decoration: InputDecoration(
                labelText: isZh ? '节点名称' : 'Node Name',
                labelStyle: TextStyle(fontSize: 11, color: cs.outline),
                hintText: isZh ? '可选，显示在节点右下角' : 'Optional, shown bottom-right',
                hintStyle: TextStyle(fontSize: 10, color: cs.outline),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              style: TextStyle(fontSize: 12, color: cs.onSurface),
              onChanged: (v) {
                node.params['node_name'] = v;
                onChanged();
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  isZh ? '颜色: ' : 'Color: ',
                  style: TextStyle(fontSize: 11, color: cs.outline),
                ),
                const SizedBox(width: 4),
                for (final c in [
                  null,
                  0xFFEF4444,
                  0xFF3B82F6,
                  0xFF10B981,
                  0xFFF59E0B,
                  0xFF8B5CF6,
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: AppControl(
                      customBorder: const CircleBorder(),
                      color: c != null ? Color(c) : null,
                      selected: nodeColorVal == c,
                      key: ValueKey('${node.id}_node_color_${c ?? 'default'}'),
                      onTap: () {
                        if (c == null) {
                          node.params.remove('node_color');
                        } else {
                          node.params['node_color'] = c;
                        }
                        onChanged();
                      },
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color:
                                nodeColorVal == c ||
                                    (c == null && nodeColorVal == null)
                                ? cs.onSurface
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        child: c == null
                            ? Icon(Icons.block, size: 10, color: cs.outline)
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
