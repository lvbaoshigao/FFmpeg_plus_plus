import 'package:flutter/widget_previews.dart';
import 'package:material_ui/material_ui.dart';

import '../models/log_entry.dart';
import '../services/log_view.dart';
import '../theme/app_control_style.dart';
import 'app_icon.dart';

/// A scan-friendly log row. Full text is revealed explicitly, never discarded.
class LogRecordCard extends StatefulWidget {
  const LogRecordCard({
    super.key,
    required this.group,
    required this.categoryLabel,
    required this.categoryColor,
    required this.selected,
    required this.onSelect,
    required this.onDetails,
    required this.onCopy,
    this.selectionMode = false,
    this.partiallySelected = false,
    this.zh = true,
    this.compact = true,
    this.fontFamily,
    this.style,
  });

  final LogEntryGroup group;
  final String categoryLabel;
  final Color categoryColor;
  final bool selected;
  final bool selectionMode;
  final bool partiallySelected;
  final VoidCallback onSelect;
  final VoidCallback onDetails;
  final VoidCallback onCopy;
  final bool zh;
  final bool compact;
  final String? fontFamily;

  /// Retained for callers; rows intentionally share the page's reading surface.
  final String? style;

  @override
  State<LogRecordCard> createState() => _LogRecordCardState();
}

class _LogRecordCardState extends State<LogRecordCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entry = widget.group.latest;
    final time = logTimestamp(entry.timestamp);
    final expandLabel = _expanded
        ? (widget.zh ? '收起日志' : 'Collapse log')
        : (widget.zh ? '展开日志' : 'Expand log');
    final textStyle =
        (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
          fontSize: 13,
          height: 1.4,
          fontFamily: widget.fontFamily,
          color: entry.category == 'error' ? scheme.error : scheme.onSurface,
        );
    final metadataStyle = textStyle.copyWith(
      fontSize: 12,
      color: scheme.onSurfaceVariant,
    );
    final metadata = Tooltip(
      message: widget.group.count > 1
          ? '${widget.group.first.timestamp.toIso8601String()} – ${entry.timestamp.toIso8601String()}'
          : entry.timestamp.toIso8601String(),
      child: Text.rich(
        key: const ValueKey('log-record-metadata'),
        TextSpan(
          children: [
            TextSpan(
              text: widget.categoryLabel,
              style: TextStyle(
                color: widget.categoryColor,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextSpan(text: ' · ${time.substring(0, 8)}'),
            if (widget.group.count > 1)
              TextSpan(text: ' · ×${widget.group.count}'),
            if (entry.source != null) TextSpan(text: ' · ${entry.source}'),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: metadataStyle,
      ),
    );
    void toggleExpanded() => setState(() => _expanded = !_expanded);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: widget.selectionMode && widget.selected
            ? scheme.primary.withValues(alpha: 0.08)
            : Colors.transparent,
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  expanded: _expanded,
                  hint: widget.selectionMode
                      ? (widget.zh
                            ? '选择日志，长按复制'
                            : 'Select log; long press to copy')
                      : (widget.zh
                            ? '展开或收起日志，长按复制'
                            : 'Expand or collapse log; long press to copy'),
                  child: AppControl(
                    onTap: widget.selectionMode
                        ? widget.onSelect
                        : toggleExpanded,
                    onSecondaryTap: widget.onCopy,
                    onLongPress: widget.onCopy,
                    borderRadius: BorderRadius.circular(8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final wide =
                                constraints.maxWidth >= 680 &&
                                MediaQuery.textScalerOf(context).scale(13) <=
                                    19.5;
                            final message = Text(
                              entry.message,
                              key: const ValueKey('log-record-message'),
                              maxLines: wide ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: textStyle,
                            );
                            if (wide) {
                              return Row(
                                children: [
                                  SizedBox(width: 240, child: metadata),
                                  const SizedBox(width: 16),
                                  Expanded(child: message),
                                ],
                              );
                            }
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                metadata,
                                const SizedBox(height: 4),
                                message,
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.selectionMode)
                Tooltip(
                  message: widget.selected
                      ? (widget.zh ? '取消选择日志' : 'Deselect log')
                      : (widget.zh ? '选择日志' : 'Select log'),
                  child: SizedBox.square(
                    dimension: 48,
                    child: Checkbox(
                      value: widget.selected
                          ? true
                          : widget.partiallySelected
                          ? null
                          : false,
                      tristate: true,
                      onChanged: (_) => widget.onSelect(),
                    ),
                  ),
                ),
              Semantics(
                expanded: _expanded,
                child: IconButton(
                  tooltip: expandLabel,
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  onPressed: toggleExpanded,
                  icon: AppIcon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                  ),
                ),
              ),
            ],
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    key: const ValueKey('log-record-expanded'),
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: SingleChildScrollView(
                      primary: false,
                      child: SelectableText(
                        formatLogEntry(entry),
                        style: textStyle,
                      ),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        tooltip: widget.zh ? '复制原始日志' : 'Copy original logs',
                        onPressed: widget.onCopy,
                        icon: const AppIcon(Icons.copy, size: 18),
                      ),
                      IconButton(
                        tooltip: widget.zh ? '查看完整日志' : 'View full log',
                        onPressed: widget.onDetails,
                        icon: const AppIcon(Icons.open_in_new, size: 18),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

@Preview(name: 'Logs · compact', group: 'Logs', size: Size(375, 540))
@Preview(
  name: 'Logs · dark large text',
  group: 'Logs',
  size: Size(375, 740),
  brightness: Brightness.dark,
  textScaleFactor: 2,
)
Widget logRecordCardPreview() => const _LogRecordCardPreview();

class _LogRecordCardPreview extends StatefulWidget {
  const _LogRecordCardPreview();

  @override
  State<_LogRecordCardPreview> createState() => _LogRecordCardPreviewState();
}

class _LogRecordCardPreviewState extends State<_LogRecordCardPreview> {
  bool selected = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          LogRecordCard(
            group: LogEntryGroup([
              for (var i = 0; i < 3; i++)
                LogEntry(
                  timestamp: DateTime(2026, 12, 7, 12, 30, i),
                  category: 'warn',
                  message: '输出目录不可写，请选择其它目录后重试。',
                ),
            ]),
            categoryLabel: '警告',
            categoryColor: scheme.error,
            selected: selected,
            onSelect: () => setState(() => selected = !selected),
            onDetails: () {},
            onCopy: () {},
          ),
        ],
      ),
    );
  }
}
