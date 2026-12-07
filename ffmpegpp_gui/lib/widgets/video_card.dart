import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../models/models.dart';
import '../pages/pipeline_editor_page.dart';
import '../providers/app_state.dart';
import '../services/saved_config_application.dart';
import '../services/thumbnail_service.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_strings.dart';
import 'animated_popup.dart';
import 'app_card.dart';
import 'app_icon.dart';

class VideoCard extends StatelessWidget {
  final VideoFile video;
  final ValueChanged<VideoFile>? onEdit;
  const VideoCard({super.key, required this.video, this.onEdit});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final clr = scheme.onSurface;
    // 细粒度订阅：不 watch 整个 AppState（进度心跳/日志 notify 会让每张
    // 视频卡高频重建），只 select 语言/ffmpeg路径/本卡的探测错误。
    final s = AppStrings.of(
      context.select<AppState, String>((s) => s.config.language),
    );
    final ffmpeg = context.select<AppState, String>((s) => s.config.ffmpegPath);
    final probeError = context.select<AppState, String?>(
      (s) => s.probeErrors[video.filepath],
    );

    // 卡片样式由「主题→样式→卡片样式」（AppConfig.cardStyle）接管
    final cardStyle = context.select<AppState, String>(
      (s) => s.config.cardStyle,
    );
    return AppCard(
      style: cardStyle,
      radius: AppDesignTokens.cardRadius,
      margin: const EdgeInsets.only(bottom: AppDesignTokens.spacing8),
      padding: const EdgeInsets.all(AppDesignTokens.spacing12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact =
              constraints.maxWidth < 520 ||
              MediaQuery.textScalerOf(context).scale(14) > 21;
          final information = Row(
            children: [
              Container(
                width: 88,
                height: 54,
                decoration: BoxDecoration(
                  color: video.parsed
                      ? Colors.black
                      : scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: video.parsed
                    ? _ThumbWidget(
                        filepath: video.filepath,
                        isAudio: video.fileMediaType == MediaType.audio,
                        ffmpeg: ffmpeg,
                      )
                    : AppIcon(
                        Icons.movie_outlined,
                        color: scheme.outline,
                        size: 28,
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      video.filename,
                      style: TextStyle(fontWeight: FontWeight.w600, color: clr),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    if (probeError != null)
                      Text(
                        probeError,
                        maxLines: compact ? null : 2,
                        overflow: compact
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.error,
                        ),
                      )
                    else if (video.parsed)
                      Text(
                        '${video.resolution}  •  ${video.durationStr}  •  ${formatFileSize(video.sizeMb)}  •  ${video.codec}',
                        maxLines: compact ? null : 2,
                        overflow: compact
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    else
                      Text(
                        s.probing,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
          final actions = Wrap(
            alignment: WrapAlignment.end,
            children: [
              IconButton(
                constraints: const BoxConstraints(
                  minWidth: AppDesignTokens.minimumTouchTarget,
                  minHeight: AppDesignTokens.minimumTouchTarget,
                ),
                visualDensity: VisualDensity.standard,
                icon: AppIcon(Icons.edit_outlined, size: 20, color: clr),
                tooltip: s.edit,
                onPressed: video.parsed
                    ? () {
                        final state = context.read<AppState>();
                        final current = state.videoById(video.id) ?? video;
                        if (onEdit != null) {
                          onEdit!(current);
                        } else {
                          _openConfig(context, state, current);
                        }
                      }
                    : null,
              ),
              IconButton(
                constraints: const BoxConstraints(
                  minWidth: AppDesignTokens.minimumTouchTarget,
                  minHeight: AppDesignTokens.minimumTouchTarget,
                ),
                visualDensity: VisualDensity.standard,
                icon: AppIcon(
                  Icons.play_arrow,
                  size: 20,
                  color: video.parsed ? scheme.primary : scheme.outline,
                ),
                tooltip: s.addToQueue,
                onPressed: video.parsed
                    ? () => context.read<AppState>().addTask(video.id)
                    : null,
              ),
              Builder(
                builder: (buttonContext) {
                  BuildContext? iconContext;
                  return IconButton(
                    constraints: const BoxConstraints(
                      minWidth: AppDesignTokens.minimumTouchTarget,
                      minHeight: AppDesignTokens.minimumTouchTarget,
                    ),
                    visualDensity: VisualDensity.standard,
                    tooltip: s.isZh ? '更多' : 'More',
                    icon: Builder(
                      builder: (context) {
                        iconContext = context;
                        return AppIcon(Icons.more_vert, size: 20, color: clr);
                      },
                    ),
                    onPressed: () {
                      final box = buttonContext.findRenderObject() as RenderBox;
                      final origin = box.localToGlobal(Offset.zero);
                      showAnimatedMenu<String>(
                        context: buttonContext,
                        position: Offset(
                          origin.dx,
                          origin.dy + box.size.height,
                        ),
                        sourceContext: iconContext,
                        items: [
                          AnimatedMenuEntry<String>(
                            value: 'apply_library',
                            child: Row(
                              children: [
                                const AppIcon(Icons.tune, size: 16),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    s.isZh
                                        ? '应用配置库'
                                        : 'Apply saved configuration',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ).then((action) {
                        if (action == 'apply_library' &&
                            buttonContext.mounted) {
                          final state = buttonContext.read<AppState>();
                          showApplySavedConfig(
                            buttonContext,
                            state,
                            state.videoById(video.id) ?? video,
                          );
                        }
                      });
                    },
                  );
                },
              ),
              IconButton(
                constraints: const BoxConstraints(
                  minWidth: AppDesignTokens.minimumTouchTarget,
                  minHeight: AppDesignTokens.minimumTouchTarget,
                ),
                visualDensity: VisualDensity.standard,
                icon: AppIcon(Icons.close, size: 18, color: clr),
                tooltip: s.remove,
                onPressed: () => context.read<AppState>().removeVideo(video.id),
              ),
            ],
          );
          if (compact) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                information,
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: actions,
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: information),
              actions,
            ],
          );
        },
      ),
    );
  }

  // 编辑统一进入节点编辑器（传统表单模式 ConfigDialog 已彻底移除）
  void _openConfig(BuildContext context, AppState state, VideoFile current) {
    Navigator.of(context).push(
      smoothRoute(
        PipelineEditorPage(
          video: current,
          onSave: (graph) {
            if (state.videoById(video.id) == null) {
              throw StateError('Cannot save pipeline: the file was removed.');
            }
            state.updateVideoConfig(video.id, video.config);
            state.updateVideoPipeline(video.id, graph);
          },
        ),
      ),
    );
  }
}

class _ThumbWidget extends StatefulWidget {
  final String filepath;
  final bool isAudio;
  final String? ffmpeg;
  const _ThumbWidget({
    required this.filepath,
    this.isAudio = false,
    this.ffmpeg,
  });
  @override
  State<_ThumbWidget> createState() => _ThumbWidgetState();
}

class _ThumbWidgetState extends State<_ThumbWidget> {
  String? _thumbPath;
  int _loadGeneration = 0;
  bool _thumbnailDirty = true;
  bool _thumbnailActive = false;

  /// 图片（截图等）不走 ffmpeg 抽帧：直接 Image.file 解码源文件，
  /// 移动端子进程抽帧失败时不再只剩占位图标。
  bool get _isImage => detectMediaType(widget.filepath) == MediaType.image;
  @override
  void initState() {
    super.initState();
    ThumbnailService.cacheRevision.addListener(_onThumbnailCacheCleared);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _thumbnailActive = TickerMode.valuesOf(context).enabled;
    _loadIfVisible();
  }

  void _loadIfVisible() {
    if (!_thumbnailDirty || !_thumbnailActive) return;
    _thumbnailDirty = false;
    _load();
  }

  void _onThumbnailCacheCleared() {
    _loadGeneration++;
    setState(() {
      _thumbPath = null;
      _thumbnailDirty = true;
    });
    _loadIfVisible();
  }

  @override
  void dispose() {
    ThumbnailService.cacheRevision.removeListener(_onThumbnailCacheCleared);
    _loadGeneration++;
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _ThumbWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filepath != widget.filepath ||
        oldWidget.ffmpeg != widget.ffmpeg ||
        oldWidget.isAudio != widget.isAudio) {
      _thumbPath = null;
      _loadGeneration++;
      _thumbnailDirty = true;
      _loadIfVisible();
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (_isImage) return;
    final p = await ThumbnailService.ensureThumbnail(
      widget.filepath,
      ffmpeg: widget.ffmpeg,
      trace: context.read<AppState>().diagnosticTrace,
      isAudio: widget.isAudio,
    );
    if (mounted && generation == _loadGeneration && p != null) {
      setState(() => _thumbPath = p);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isImage) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.file(
          File(widget.filepath),
          fit: BoxFit.cover,
          width: 88,
          height: 54,
          // 缩略图按显示尺寸 3x 封顶解码
          cacheWidth: 264,
          errorBuilder: (_, _, _) => AppIcon(
            Icons.image_outlined,
            color: Theme.of(context).colorScheme.outline,
            size: 24,
          ),
        ),
      );
    }
    if (_thumbPath != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.file(
          File(_thumbPath!),
          key: ValueKey((_thumbPath, ThumbnailService.cacheRevision.value)),
          fit: widget.isAudio ? BoxFit.contain : BoxFit.cover,
          width: 88,
          height: 54,
          // 缩略图源是整帧视频（1080p 解码 ~8MB/张），按显示尺寸 3x 封顶解码
          cacheWidth: 264,
        ),
      );
    }
    return AppIcon(
      Icons.music_note,
      color: Theme.of(context).colorScheme.outline,
      size: 24,
    );
  }
}
