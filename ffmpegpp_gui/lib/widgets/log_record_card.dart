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
    this.zh = true,
    this.compact = true,
    this.fontFamily,
    this.style,
  });

  final LogEntryGroup group;
  final String categoryLabel;
  final Color categoryColor;
  final bool selected;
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
    final surface = selected
        ? scheme.surfaceContainerHigh
        : scheme.surfaceContainerLow;
    final card = Material(
      color: style == null
          ? surface
          : selected
          ? scheme.primary.withValues(alpha: 0.06)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? scheme.outline : scheme.outlineVariant,
          width: selected ? 1.5 : 0.7,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        hint: zh ? '点击查看完整日志，长按复制' : 'Open full log; long press to copy',
        child: InkWell(
          onTap: onDetails,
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
                        Text.rich(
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
                Semantics(
                  selected: selected,
                  child: IconButton(
                    tooltip: selected
                        ? (zh ? '取消选择日志' : 'Deselect log')
                        : (zh ? '选择日志' : 'Select log'),
                    onPressed: onSelect,
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    visualDensity: VisualDensity.standard,
                    icon: Icon(
                      selected
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 18,
                      color: selected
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
    );
    return style == null
        ? card
        : AppCard(style: style!, radius: 12, child: card);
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
