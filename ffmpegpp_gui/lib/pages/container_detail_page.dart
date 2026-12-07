import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../models/models.dart';
import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../services/file_picker_gate.dart';
import '../services/picked_media_files.dart';
import '../services/saved_config_application.dart';
import '../services/thumbnail_service.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_strings.dart';
import '../widgets/adaptive_top_bar.dart';
import '../widgets/animated_popup.dart';
import '../widgets/app_alert_dialog.dart';
import '../widgets/app_card.dart';
import '../widgets/glass_panel.dart';
import '../widgets/mobile_glass_pill.dart';
import '../widgets/mobile_top_bar.dart';
import '../widgets/mobile_ui.dart';
// 统一下拉/弹出菜单样式（圆角 14 + 200ms 缩放展开，替代 PopupMenuButton）
import '../widgets/option_menu_bar.dart';
import '../widgets/wallpaper_background.dart';
// Linux 客户端修饰（CSD）：统一使用全应用唯一的 window_chrome.dart 实现。
import '../widgets/window_chrome.dart';
import '../widgets/toast.dart';
import 'pipeline_editor_page.dart';

class ContainerDetailPage extends StatefulWidget {
  final String containerId;
  const ContainerDetailPage({super.key, required this.containerId});
  @override
  State<ContainerDetailPage> createState() => _ContainerDetailPageState();
}

class _ContainerDetailPageState extends State<ContainerDetailPage> {
  int? _editingIndex;
  final _indexCtrl = TextEditingController();
  int _importGeneration = 0;

  @override
  void didUpdateWidget(ContainerDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.containerId != widget.containerId) _importGeneration++;
  }

  // 最大化图标状态 / 窗口拖动 / 最小化 / 关闭全部由 widgets/window_chrome.dart
  // 的 WindowChrome 自己维护，本页不再需要 WindowListener 与 _isMaximized。
  @override
  void dispose() {
    _indexCtrl.dispose();
    super.dispose();
  }

  FileContainer? _container(AppState state) =>
      state.containers.where((c) => c.id == widget.containerId).firstOrNull;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final s = AppStrings.of(state.config.language);
    final scheme = Theme.of(context).colorScheme;
    final container = _container(state);
    if (container == null) {
      // 空态同样要走 WindowChrome：本页是 pushed 全屏路由，Linux 上路由会
      // 盖住主窗口的 CSD 标题栏，不套的话这一页既不能拖动也无法关闭。
      return withWallpaper(
        context,
        WindowChrome(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Column(
              children: [
                AdaptiveTopBar(
                  compactBuilder: (_) => MobileSubPageTopBar(
                    title: Text(s.isZh ? '容器不存在' : 'Container not found'),
                  ),
                  expandedBuilder: (context) => GlassTopBar(
                    title: Row(
                      children: [
                        IconButton(
                          tooltip: MaterialLocalizations.of(context)
                              .backButtonTooltip,
                          icon: const Icon(Icons.arrow_back),
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                        Expanded(
                          child: Text(
                            s.isZh ? '容器不存在' : 'Container not found',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Text(s.isZh ? '容器不存在' : 'Container not found'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final items = container.sortedItems;
    final files = container.items
        .map((item) => state.videoById(item.fileId))
        .whereType<VideoFile>()
        .toList();
    final hasParsed = files.any((v) => v.parsed);

    final listWidget = items.isEmpty
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.folder_open,
                  size: 48,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(height: 8),
                Text(
                  s.isZh
                      ? '容器为空，点击 + 添加文件'
                      : 'Empty container, tap + to add files',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          )
        : ListView.builder(
            // 开窗卡所在列表必须关（见 app_card 的 _WallpaperWindowPainter）
            addRepaintBoundaries: false,
            // 移动端与其它二级页统一（左右 12、下 16）；桌面端保持原内边距。
            // 移动端顶部要含沉浸顶栏高度（insetOf），否则首行被药丸压住。
            padding: isMobilePlatform
                ? MobileUi.subListPadding(
                    top: ImmersiveTopBar.insetOf(context) + 4,
                    bottom: 16,
                  )
                : const EdgeInsets.fromLTRB(16, 4, 16, 16),
            itemCount: items.length,
            itemBuilder: (ctx, i) {
              final item = items[i];
              // O(1) 查表：原先是 itemBuilder 内对 state.videos 的线性扫描，
              // 列表整体退化为 O(items²)（items 可达数百）。
              final video = state.videoById(item.fileId);
              if (video == null) return const SizedBox.shrink();
              return _buildItem(state, s, scheme, container, item, video);
            },
          );

    // 工具栏按钮
    final toolbarActions = <Widget>[
      IconButton(
        icon: const Icon(Icons.edit_note, size: 20),
        tooltip: s.isZh ? '编辑节点图' : 'Edit Pipeline',
        onPressed: hasParsed ? () => _editPipeline(state, container) : null,
      ),
      IconButton(
        icon: const Icon(Icons.drive_file_rename_outline, size: 20),
        tooltip: s.isZh ? '重命名' : 'Rename',
        onPressed: () => _rename(state, container, s),
      ),
      IconButton(
        icon: const Icon(Icons.add, size: 20),
        tooltip: s.containerAddFiles,
        onPressed: () => _addFiles(state),
      ),
      // 排序菜单：统一为 ScaleMenuButton（圆角 14 浮层 + 200ms 缩放展开），
      // 不再是系统 PopupMenuButton 的直角瞬时弹出。
      ScaleMenuButton<ContainerSortMode>(
        icon: Icons.sort,
        iconSize: 20,
        tooltip: s.isZh ? '排序' : 'Sort',
        items: [
          OptionItem(ContainerSortMode.name, s.containerSortName),
          OptionItem(ContainerSortMode.size, s.containerSortSize),
          OptionItem(ContainerSortMode.duration, s.containerSortDuration),
        ],
        onSelected: (mode) => state.sortContainerBy(container.id, mode),
      ),
      const SizedBox(width: 8),
    ];

    final containerTitle = GestureDetector(
      onDoubleTap: () => _rename(state, container, s),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.folder_special, size: 18, color: scheme.primary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              container.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            '  (${container.fileCount})',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
    final compactTopBar = MobileSubPageTopBar(
      inlineActionLimit: 4,
      title: containerTitle,
      actions: [
        MobileGlassPillAction(
          icon: Icons.edit_note,
          tooltip: s.isZh ? '编辑节点图' : 'Edit Pipeline',
          color: hasParsed ? scheme.onSurface : scheme.outlineVariant,
          onTap: hasParsed ? () => _editPipeline(state, container) : null,
        ),
        MobileGlassPillAction(
          icon: Icons.drive_file_rename_outline,
          tooltip: s.isZh ? '重命名' : 'Rename',
          color: scheme.onSurface,
          onTap: () => _rename(state, container, s),
        ),
        // 分组：容器本身（编辑节点图 / 重命名）| 容器内容（添加文件 / 排序）。
        const MobileActionGroupBreak(),
        MobileGlassPillAction(
          icon: Icons.add,
          tooltip: s.containerAddFiles,
          color: scheme.onPrimary,
          bg: scheme.primary,
          onTap: () => _addFiles(state),
        ),
        // 排序菜单：与桌面端同一个 ScaleMenuButton（浮层宽度由 menuWidth 控制，
        // 不再依赖 PopupMenuButton 的 constraints 去压制菜单宽度）。
        ScaleMenuButton<ContainerSortMode>(
          icon: Icons.sort,
          iconSize: 19,
          size: AppDesignTokens.minimumTouchTarget,
          tooltip: s.isZh ? '排序' : 'Sort',
          items: [
            OptionItem(ContainerSortMode.name, s.containerSortName),
            OptionItem(ContainerSortMode.size, s.containerSortSize),
            OptionItem(ContainerSortMode.duration, s.containerSortDuration),
          ],
          onSelected: (mode) => state.sortContainerBy(container.id, mode),
        ),
      ],
    );
    final Widget content = isMobilePlatform
        ? ImmersiveTopBar(bar: compactTopBar, child: listWidget)
        : Column(
            children: [
              AdaptiveTopBar(
                compactBuilder: (_) => compactTopBar,
                expandedBuilder: (context) => GlassTopBar(
                  title: Row(
                    children: [
                      IconButton(
                        tooltip: MaterialLocalizations.of(context)
                            .backButtonTooltip,
                        icon: const Icon(Icons.arrow_back, size: 20),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 4),
                      Expanded(child: containerTitle),
                    ],
                  ),
                  actions: toolbarActions,
                ),
              ),
              Expanded(child: listWidget),
            ],
          );

    // Linux 客户端修饰（CSD）：统一使用 widgets/window_chrome.dart。
    //  * WindowChrome 必须放在 withWallpaper 的**内层**：标题栏玻璃用
    //    BackdropFilter 采样同一棵树里更早绘制的像素，套在壁纸外层只会透出
    //    窗口底色；
    //  * 不传 title / onBack：本页已自带工具栏（桌面）与药丸顶栏（移动端），
    //    避免出现「两层标题 / 两个返回」；
    //  * macOS/Windows 走系统标题栏，WindowChrome 内部自动 no-op，
    //    不会出现「双标题栏 + 重复窗口按钮」。
    // 历史上本页自绘过一份 _buildCsdTitleBar + _CsdBtn，现已删除（与主窗口、
    // 节点编辑器、独立面板统一到同一份实现，避免四处漂移）。
    return _withWallpaper(
      context,
      WindowChrome(
        child: Scaffold(backgroundColor: Colors.transparent, body: content),
      ),
    );
  }

  Widget _buildItem(
    AppState state,
    AppStrings s,
    ColorScheme scheme,
    FileContainer container,
    ContainerItem item,
    VideoFile video,
  ) {
    final clr = scheme.onSurface;
    final isEditing = _editingIndex == item.index;

    void beginIndexEdit() => setState(() {
      _editingIndex = item.index;
      _indexCtrl.text = '${item.index}';
    });
    void submitIndex(String value) {
      final index = int.tryParse(value);
      if (index != null && index > 0 && index <= container.items.length) {
        state.updateContainerItemIndex(container.id, item.fileId, index);
      }
      setState(() => _editingIndex = null);
    }

    final indexControl = isEditing
        ? SizedBox(
            width: 128,
            child: TextField(
              key: ValueKey('container_index_editor_${item.fileId}'),
              controller: _indexCtrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              textAlign: TextAlign.center,
              decoration: InputDecoration(
                labelText: s.isZh ? '序号' : 'Order',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  visualDensity: VisualDensity.standard,
                  tooltip: s.isZh ? '应用序号' : 'Apply order',
                  onPressed: () => submitIndex(_indexCtrl.text),
                  icon: const Icon(Icons.check, size: 20),
                ),
              ),
              onSubmitted: submitIndex,
            ),
          )
        : Tooltip(
            message: s.isZh ? '编辑序号' : 'Edit order',
            child: TextButton(
              key: ValueKey('container_index_${item.fileId}'),
              onPressed: beginIndexEdit,
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.all(8),
                foregroundColor: scheme.onPrimaryContainer,
                backgroundColor: scheme.primaryContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                '${item.index}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          );
    final thumbnail = ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: _Thumb(
        key: ValueKey((
          video.filepath,
          video.fileMediaType,
          state.config.ffmpegPath,
        )),
        filepath: video.filepath,
        isAudio: video.fileMediaType == MediaType.audio,
        ffmpeg: state.config.ffmpegPath,
      ),
    );
    final moreAction = Builder(
      builder: (buttonContext) {
        BuildContext? iconContext;
        return IconButton(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          visualDensity: VisualDensity.standard,
          icon: Builder(
            builder: (context) {
              iconContext = context;
              return const Icon(Icons.more_vert);
            },
          ),
          tooltip: s.isZh ? '更多' : 'More',
          onPressed: () {
            final box = buttonContext.findRenderObject() as RenderBox;
            final origin = box.localToGlobal(Offset.zero);
            showAnimatedMenu<String>(
              context: buttonContext,
              position: Offset(origin.dx, origin.dy + box.size.height),
              sourceContext: iconContext,
              items: [
                AnimatedMenuEntry<String>(
                  value: 'apply',
                  child: Text(
                    s.isZh
                        ? '应用到文件（不覆盖容器流程）'
                        : 'Apply to file (does not change container pipeline)',
                  ),
                ),
                AnimatedMenuEntry<String>(
                  value: item.index > 1 ? 'up' : null,
                  child: Text(s.isZh ? '上移' : 'Move up'),
                ),
                AnimatedMenuEntry<String>(
                  value: item.index < container.items.length ? 'down' : null,
                  child: Text(s.isZh ? '下移' : 'Move down'),
                ),
                AnimatedMenuEntry<String>(
                  value: 'index',
                  child: Text(s.isZh ? '编辑序号' : 'Edit order'),
                ),
                AnimatedMenuEntry<String>(
                  value: 'remove',
                  child: Text(s.remove),
                ),
              ],
            ).then((action) {
              if (!buttonContext.mounted || action == null) return;
              switch (action) {
                case 'apply':
                  showApplySavedConfig(
                    buttonContext,
                    state,
                    video,
                    fileOnlyInContainer: true,
                  );
                case 'up':
                  if (item.index > 1) {
                    _swapItems(state, container, item.index, item.index - 1);
                  }
                case 'down':
                  if (item.index < container.items.length) {
                    _swapItems(state, container, item.index, item.index + 1);
                  }
                case 'index':
                  beginIndexEdit();
                case 'remove':
                  state.removeFileFromContainer(container.id, item.fileId);
              }
            });
          },
        );
      },
    );
    final row = Padding(
      padding: const EdgeInsets.all(AppDesignTokens.spacing12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact =
              constraints.maxWidth < 480 ||
              MediaQuery.textScalerOf(context).scale(14) > 21;
          final information = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                video.filename,
                maxLines: compact ? 3 : 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w600, color: clr),
              ),
              const SizedBox(height: AppDesignTokens.spacing4),
              Text(
                video.parsed
                    ? '${video.resolution != "N/A" ? "${video.resolution}  •  " : ""}${video.durationStr}  •  ${formatFileSize(video.sizeMb)}'
                    : s.probing,
                maxLines: compact ? null : 2,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          );
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    indexControl,
                    const SizedBox(width: 8),
                    thumbnail,
                    const Spacer(),
                    moreAction,
                  ],
                ),
                const SizedBox(height: AppDesignTokens.spacing12),
                information,
              ],
            );
          }
          return Row(
            children: [
              indexControl,
              const SizedBox(width: AppDesignTokens.spacing12),
              thumbnail,
              const SizedBox(width: AppDesignTokens.spacing12),
              Expanded(child: information),
              moreAction,
            ],
          );
        },
      ),
    );
    return AppCard(
      style: state.config.cardStyle,
      radius: AppDesignTokens.cardRadius,
      margin: const EdgeInsets.only(bottom: AppDesignTokens.spacing8),
      child: row,
    );
  }

  void _swapItems(AppState state, FileContainer container, int idxA, int idxB) {
    state.swapContainerItems(container.id, idxA, idxB);
  }

  void _rename(AppState state, FileContainer container, AppStrings s) {
    var name = container.name;
    showDialog(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AppAlertDialog(
          title: Text(
            s.isZh ? '重命名容器' : 'Rename Container',
            style: TextStyle(color: cs.onSurface),
          ),
          content: TextFormField(
            initialValue: name,
            onChanged: (value) => name = value,
            autofocus: true,
            style: TextStyle(color: cs.onSurface),
            decoration: InputDecoration(
              hintText: s.isZh ? '容器名称' : 'Container name',
              hintStyle: TextStyle(color: cs.outline),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.isZh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (!mounted || !ctx.mounted) return;
                final trimmedName = name.trim();
                if (trimmedName.isNotEmpty) {
                  state.renameContainer(container.id, trimmedName);
                }
                Navigator.pop(ctx);
              },
              child: Text(s.isZh ? '确定' : 'OK'),
            ),
          ],
        );
      },
    );
  }

  void _editPipeline(AppState state, FileContainer container) {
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

  Widget _withWallpaper(BuildContext context, Widget child) =>
      withWallpaper(context, child);

  void _showImportError(AppState state, Object error) {
    if (!mounted) return;
    state.addLog('Import failed: $error', category: 'error');
    final s = AppStrings.of(state.config.language);
    showToast(
      context,
      s.isZh ? '导入失败: $error' : 'Import failed: $error',
      type: ToastType.error,
    );
  }

  Future<void> _addFiles(AppState state) async {
    final containerId = widget.containerId;
    final generation = _importGeneration;
    final route = ModalRoute.of(context);
    bool isCurrent() =>
        mounted &&
        generation == _importGeneration &&
        widget.containerId == containerId &&
        (route?.isCurrent ?? true) &&
        state.containers.any((container) => container.id == containerId);
    try {
      await FilePickerGate.run<void>(
        () => state.withMediaImport(() async {
          final files = await FilePicker.pickFiles(
            type: FileType.custom,
            allowedExtensions: [
              'mp4',
              'mkv',
              'mov',
              'avi',
              'webm',
              'flv',
              'wmv',
              'ts',
              'mpg',
              'mpeg',
              'm4v',
              '3gp',
              ...kAudioExts,
              'png',
              'jpg',
              'jpeg',
              'bmp',
              'webp',
              'tiff',
              'tif',
            ],
          );
          if (!isCurrent() || files.isEmpty) return;
          final prepared = await PickedMediaFiles.prepare(files);
          if (!isCurrent()) {
            await prepared.discardCopies();
            return;
          }
          if (prepared.failures.isNotEmpty) {
            _showImportError(
              state,
              prepared.failures
                  .map((failure) => '${failure.name}: ${failure.error}')
                  .join('; '),
            );
          }
          if (prepared.paths.isNotEmpty) {
            await state.addFilesToContainer(containerId, prepared.paths);
          }
        }),
      );
    } catch (error) {
      if (isCurrent()) _showImportError(state, error);
    }
  }
}

class _Thumb extends StatefulWidget {
  final String filepath;
  final bool isAudio;
  final String? ffmpeg;
  const _Thumb({
    super.key,
    required this.filepath,
    this.isAudio = false,
    this.ffmpeg,
  });
  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  String? _path;
  int _loadGeneration = 0;
  bool _thumbnailDirty = true;
  bool _thumbnailActive = false;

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
      _path = null;
      _thumbnailDirty = true;
    });
    _loadIfVisible();
  }

  @override
  void didUpdateWidget(covariant _Thumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filepath != widget.filepath ||
        oldWidget.ffmpeg != widget.ffmpeg ||
        oldWidget.isAudio != widget.isAudio) {
      _loadGeneration++;
      _path = null;
      _thumbnailDirty = true;
      _loadIfVisible();
    }
  }

  @override
  void dispose() {
    ThumbnailService.cacheRevision.removeListener(_onThumbnailCacheCleared);
    _loadGeneration++;
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final p = await ThumbnailService.ensureThumbnail(
      widget.filepath,
      ffmpeg: widget.ffmpeg,
      trace: context.read<AppState>().diagnosticTrace,
      isAudio: widget.isAudio,
    );
    if (mounted && generation == _loadGeneration && p != null) {
      setState(() => _path = p);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 缩略图按显示尺寸 3x 封顶解码（1080p 源 ~8MB/张）
    if (_path != null) {
      return Image.file(
        File(_path!),
        key: ValueKey((_path, ThumbnailService.cacheRevision.value)),
        width: 40,
        height: 25,
        cacheWidth: 120,
        fit: widget.isAudio ? BoxFit.contain : BoxFit.cover,
      );
    }
    return Icon(
      widget.isAudio ? Icons.music_note : Icons.movie_outlined,
      size: 16,
      color: Theme.of(context).colorScheme.outline,
    );
  }
}
