import 'package:material_ui/material_ui.dart';

import '../theme/app_semantic_colors.dart';
import '../theme/app_strings.dart';
import 'app_slider.dart';

/// Presentation only: the settings card owns detection, file picking and install.
class FfmpegStatusPanel extends StatelessWidget {
  const FfmpegStatusPanel({
    super.key,
    required this.strings,
    required this.checking,
    required this.found,
    required this.version,
    required this.path,
    required this.onDetect,
    this.mobileBundled = false,
    this.onInstall,
    this.onBrowse,
    this.onDelete,
    this.links = const [],
  });

  final AppStrings strings;
  final bool checking;
  final bool found;
  final String version;
  final String path;
  final bool mobileBundled;
  final VoidCallback onDetect;
  final VoidCallback? onInstall;
  final VoidCallback? onBrowse;
  final VoidCallback? onDelete;
  final List<Widget> links;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isZh = strings.isZh;
    final statusColor = checking
        ? scheme.primary
        : found
        ? scheme.sem.success
        : scheme.sem.warning;
    final title = checking
        ? (isZh ? '正在检测 FFmpeg…' : 'Detecting FFmpeg…')
        : found
        ? strings.ffmpegFound
        : mobileBundled
        ? (isZh ? '内置 FFmpeg 加载中…' : 'Bundled FFmpeg loading…')
        : strings.ffmpegNotFound;
    final description = checking
        ? (isZh
              ? '正在确认运行环境，请稍候'
              : 'Checking the runtime environment. Please wait.')
        : mobileBundled
        ? (isZh
              ? '移动端已内置 FFmpeg 库，无需额外安装'
              : 'FFmpeg is bundled with the app on mobile — no installation needed')
        : found
        ? (isZh ? '音视频处理环境已就绪' : 'Ready for audio and video processing')
        : (isZh
              ? '自动安装，或选择本机已有的 FFmpeg'
              : 'Install FFmpeg or choose an existing executable');
    final actionStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
      textStyle: WidgetStatePropertyAll(
        Theme.of(context).textTheme.labelLarge
            ?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            // Stack before large text leaves too little space beside the icon.
            final textScale = MediaQuery.textScalerOf(context).scale(17) / 17;
            final stacked = constraints.maxWidth / textScale < 230;
            final statusIcon = ExcludeSemantics(
              child: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: statusColor.withValues(alpha: 0.24),
                  ),
                ),
                alignment: Alignment.center,
                child: checking
                    ? SizedBox.square(
                        dimension: 26,
                        child: AppCircularProgressIndicator(color: statusColor),
                      )
                    : Icon(
                        found ? Icons.check_circle_outline : Icons.info_outline,
                        size: 27,
                        color: statusColor,
                      ),
              ),
            );
            final heading = Semantics(
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    description,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            );
            return stacked
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [statusIcon, const SizedBox(height: 12), heading],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      statusIcon,
                      const SizedBox(width: 12),
                      Expanded(child: heading),
                    ],
                  );
          },
        ),
        if (version.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            strings.aboutVersion,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          Text(
            version,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              height: 1.45,
              color: scheme.onSurface,
            ),
          ),
        ],
        if (path.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            strings.ffmpegPath,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          Text(
            path,
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 18),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (!mobileBundled && !found && onInstall != null)
              FilledButton.icon(
                onPressed: checking ? null : onInstall,
                style: actionStyle,
                icon: const Icon(Icons.download_outlined, size: 18),
                label: Text(isZh ? '自动安装 FFmpeg' : 'Install FFmpeg'),
              ),
            OutlinedButton.icon(
              onPressed: checking ? null : onDetect,
              style: actionStyle,
              icon: Icon(
                found || mobileBundled ? Icons.refresh : Icons.search,
                size: 18,
              ),
              label: Text(
                found || mobileBundled
                    ? strings.recheck
                    : (isZh ? '检测' : 'Detect'),
              ),
            ),
            if (!mobileBundled && !found && onBrowse != null)
              TextButton.icon(
                onPressed: checking ? null : onBrowse,
                style: actionStyle,
                icon: const Icon(Icons.folder_open_outlined, size: 18),
                label: Text(isZh ? '手动选择' : 'Manual'),
              ),
            if (!mobileBundled && found && onDelete != null)
              TextButton.icon(
                onPressed: checking ? null : onDelete,
                style: actionStyle.copyWith(
                  foregroundColor: WidgetStateProperty.resolveWith(
                    (states) => states.contains(WidgetState.disabled)
                        ? scheme.onSurface.withValues(alpha: 0.38)
                        : scheme.error,
                  ),
                ),
                icon: const Icon(Icons.delete_outline, size: 18),
                label: Text(isZh ? '删除' : 'Delete'),
              ),
          ],
        ),
        if (links.isNotEmpty) ...[
          const SizedBox(height: 16),
          Divider(
            height: 1,
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 4, runSpacing: 4, children: links),
        ],
      ],
    );
  }
}
