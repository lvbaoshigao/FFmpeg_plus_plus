import 'package:material_ui/material_ui.dart';

/// A static content illustration; the Android/OPPO system draws the actual card.
class ProgressNotificationPreview extends StatelessWidget {
  const ProgressNotificationPreview({super.key, required this.isZh});

  final bool isZh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // The progress accent is intentionally blue in both light and dark themes.
    final progressBlue = theme.brightness == Brightness.dark
        ? Colors.blue.shade200
        : Colors.blue.shade800;
    final text = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            isZh ? '进度卡样式示意 · 以系统显示为准' : 'Illustration · Actual appearance is controlled by the system',
            style: text,
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final file = Text(
                '旅行记录_4K.mp4',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              );
              final progress = Text(
                '42%',
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: progressBlue,
                  fontWeight: FontWeight.w700,
                ),
              );
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              if (constraints.maxWidth / scale < 260) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [file, const SizedBox(height: 8), progress],
                );
              }
              return Row(
                children: [
                  Expanded(child: file),
                  const SizedBox(width: 16),
                  progress,
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          Text(
            isZh ? '正在转码 · 视频编码' : 'Transcoding · Video encoding',
            style: text,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              Text('2.1x', style: text),
              Text(isZh ? '剩余 00:48' : '00:48 remaining', style: text),
              Text(isZh ? '队列 2 项' : '2 in queue', style: text),
            ],
          ),
          const SizedBox(height: 16),
          LinearProgressIndicator(
            value: 0.42,
            minHeight: 4,
            borderRadius: BorderRadius.circular(4),
            color: progressBlue,
            backgroundColor: scheme.surfaceContainerHighest,
            semanticsLabel: isZh ? '示意进度' : 'Illustrative progress',
            semanticsValue: '42%',
          ),
        ],
      ),
    );
  }
}
