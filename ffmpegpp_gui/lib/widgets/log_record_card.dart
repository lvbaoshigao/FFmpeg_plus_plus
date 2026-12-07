import 'package:flutter/widget_previews.dart';
import 'package:material_ui/material_ui.dart';

import '../models/log_entry.dart';
import '../services/log_view.dart';
import 'app_card.dart';

/// Compact summary with explicit selection and access to the original records.
class LogRecordCard extends StatelessWidget {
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

  /// The page supplies its preset; standalone previews keep a solid fallback.
  final String? style;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entry = group.latest;
    final timestamp = logTimestamp(entry.timestamp);
    final timeLabel = timestamp.substring(
      0,
      MediaQuery.textScalerOf(context).scale(12) > 16 ? 5 : 8,
    );
    final countLabel = '×${group.count}';
    final textStyle =
        (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
          fontSize: compact ? 13 : 12,
          height: 1.4,
          fontFamily: fontFamily,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
          color: scheme.onSurface,
        );
    final metadataStyle = textStyle.copyWith(
      fontSize: 12,
      height: 1.3,
      color: scheme.onSurfaceVariant,
    );
    final activeSelection = selectionMode && selected;
    final surface = activeSelection
        ? scheme.surfaceContainerHigh
        : scheme.surfaceContainerLow;
    final card = Material(
      color: style == null
          ? surface
          : activeSelection
          ? scheme.primary.withValues(alpha: 0.06)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: activeSelection ? scheme.outline : scheme.outlineVariant,
          width: activeSelection ? 1.5 : 0.7,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        hint: selectionMode
            ? (zh ? '点击选择日志，长按复制' : 'Select log; long press to copy')
            : (zh ? '点击查看完整日志，长按复制' : 'Open full log; long press to copy'),
        child: InkWell(
          onTap: selectionMode ? onSelect : onDetails,
          onLongPress: onCopy,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(top: 6, end: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Tooltip(
                          message: group.count > 1
                              ? '${group.first.timestamp.toIso8601String()} – ${entry.timestamp.toIso8601String()}'
                              : entry.timestamp.toIso8601String(),
                          child: Text.rich(
                            key: const ValueKey('log-record-metadata'),
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: categoryLabel,
                                  style: TextStyle(
                                    color: categoryColor,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                TextSpan(text: ' · $timeLabel'),
                                if (group.count > 1)
                                  TextSpan(text: ' · $countLabel'),
                              ],
                            ),
                            style: metadataStyle,
                          ),
                        ),
                        if (entry.source != null)
                          Text(
                            entry.source!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: metadataStyle,
                          ),
                        const SizedBox(height: 2),
                        Text(
                          entry.message,
                          key: const ValueKey('log-record-message'),
                          maxLines: compact ? 5 : 8,
                          overflow: TextOverflow.ellipsis,
                          style: textStyle.copyWith(
                            color: entry.category == 'error'
                                ? scheme.error
                                : scheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (selectionMode)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Tooltip(
                        message: selected
                            ? (zh ? '取消选择日志' : 'Deselect log')
                            : (zh ? '选择日志' : 'Select log'),
                        child: SizedBox(
                          width: 48,
                          height: 48,
                          child: Checkbox(
                            value: selected
                                ? true
                                : partiallySelected
                                ? null
                                : false,
                            tristate: true,
                            onChanged: (_) => onSelect(),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: zh ? '查看完整日志' : 'View full log',
                        onPressed: onDetails,
                        icon: const Icon(Icons.open_in_new, size: 18),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1200),
        child: style == null
            ? card
            : AppCard(style: style!, radius: 12, child: card),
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
