import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../theme/app_accent_surface.dart';
import '../theme/app_control_style.dart';
import '../theme/app_semantic_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive_top_bar.dart';
import '../widgets/app_icon.dart';
import '../widgets/glass_panel.dart';
import '../widgets/mobile_glass_pill.dart';
import '../widgets/mobile_top_bar.dart';
import '../widgets/mobile_ui.dart';
import '../widgets/toast.dart';
import '../widgets/wallpaper_background.dart';
import '../widgets/window_chrome.dart';

class LogPage extends StatefulWidget {
  const LogPage({super.key, this.embedded = false});

  /// Whether the app shell already provides the wallpaper and window chrome.
  final bool embedded;

  @override
  State<LogPage> createState() => _LogPageState();
}

class _LogPageState extends State<LogPage> {
  static const _filters = [
    'all',
    'info',
    'ffmpeg',
    'progress',
    'error',
    'trace',
  ];
  static const _filterTextStyle = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w600,
    height: 1.2,
  );

  static TextStyle _filterStyleOf(BuildContext context) =>
      (Theme.of(context).textTheme.labelLarge ?? const TextStyle()).merge(
        _filterTextStyle,
      );

  // Measure the same text used by the filters. Large system fonts can grow the
  // surface without adding oversized padding at the default text scale.
  static ({double surface, double target}) _filterHeights(
    BuildContext context,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: 'Ag 日志', style: _filterStyleOf(context)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final surface = math.max(32.0, painter.height + 12);
    painter.dispose();
    return (surface: surface, target: math.max(44.0, surface));
  }

  static double _filterBarExtent(BuildContext context) =>
      _filterHeights(context).target + 8;

  final Set<LogEntry> _selected = {};
  String _filter = 'all';

  String _filterLabel(String filter, bool zh) =>
      filter == 'all' ? (zh ? '全部' : 'All') : _categoryLabel(filter, zh);

  String _categoryLabel(String category, bool zh) => switch (category) {
    'info' => zh ? '信息' : 'Info',
    'progress' => zh ? '进度' : 'Progress',
    'error' => zh ? '错误' : 'Error',
    'ffmpeg' => 'FFmpeg',
    'audit' => zh ? '审计' : 'Audit',
    'warn' => zh ? '警告' : 'Warning',
    'trace' => zh ? '探针' : 'Trace',
    _ => zh ? '一般' : 'General',
  };

  @override
  Widget build(BuildContext context) {
    return Selector<AppState, (int, String, String)>(
      selector: (_, state) =>
          (state.logVersion, state.config.language, state.config.cardStyle),
      builder: (context, key, _) {
        final (_, language, cardStyle) = key;
        final entries = context.read<AppState>().logEntries;
        final scheme = Theme.of(context).colorScheme;
        final zh = language == 'zh';
        final filtered = _filter == 'all'
            ? entries
            : entries.where((entry) => entry.category == _filter).toList();
        // The bounded log can evict old rows while users are selecting them.
        // Track entries by identity so eviction never selects a different row.
        final selection = _selected.isEmpty
            ? const <LogEntry>[]
            : filtered.where(_selected.contains).toList(growable: false);
        _selected.retainAll(selection);

        final toolbar = _toolbar(scheme, filtered, selection, zh);
        final filters = _filterBar(scheme, zh);
        // 空态也要让出同一份「顶栏 + 筛选条」的高度，否则矮屏 / 大字号下
        // 提示语会落在悬浮栏后面（原先只有非空列表预留了 topInset）。
        final topInset = isMobilePlatform
            ? ImmersiveTopBar.insetOf(context) + _filterBarExtent(context)
            : 0.0;
        final Widget list = filtered.isEmpty
            ? _emptyState(scheme, zh, topInset: topInset)
            : _buildList(filtered, scheme, cardStyle, zh, topInset: topInset);
        final content = Scaffold(
          backgroundColor: Colors.transparent,
          body: isMobilePlatform
              ? ImmersiveTopBar(
                  bar: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [toolbar, filters],
                  ),
                  child: list,
                )
              : Column(
                  children: [
                    toolbar,
                    filters,
                    Expanded(child: list),
                  ],
                ),
        );
        if (widget.embedded) return content;
        return withWallpaper(context, WindowChrome(child: content));
      },
    );
  }

  Widget _emptyState(ColorScheme scheme, bool zh, {required double topInset}) {
    final message = _filter == 'trace'
        ? (zh ? '暂无探针日志' : 'No trace entries yet')
        : (zh ? '暂无日志' : 'No logs yet');
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: EdgeInsets.only(top: topInset),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(0, constraints.maxHeight - topInset),
            minWidth: constraints.maxWidth,
          ),
          child: Center(
            child: Text(
              message,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbar(
    ColorScheme scheme,
    List<LogEntry> filtered,
    List<LogEntry> selection,
    bool zh,
  ) {
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        Flexible(
          child: Text(
            zh ? '日志' : 'Logs',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
        ),
        Flexible(
          child: Text(
            '${filtered.length} ${zh ? '条' : 'entries'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ),
        if (selection.isNotEmpty)
          Flexible(
            child: Text(
              '${zh ? '已选' : 'Selected'} ${selection.length}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: scheme.primary),
            ),
          ),
      ],
    );
    final actions =
        <({IconData icon, String label, Color color, VoidCallback run})>[
          if (selection.isNotEmpty)
            (
              icon: Icons.copy,
              label: zh ? '复制选中' : 'Copy selected',
              color: scheme.onSurface,
              run: () => _copyEntries(selection, zh),
            ),
          (
            icon: Icons.copy_all,
            label: zh ? '复制全部' : 'Copy all',
            color: scheme.onSurface,
            run: () => _copyEntries(filtered, zh),
          ),
          (
            icon: Icons.delete_outline,
            label: zh ? '清空' : 'Clear',
            color: scheme.error,
            run: () {
              setState(_selected.clear);
              context.read<AppState>().clearLogs();
            },
          ),
        ];
    return AdaptiveTopBar(
      compactBuilder: (_) {
        final pillActions = [
          for (final action in actions)
            MobileGlassPillAction(
              icon: action.icon,
              tooltip: action.label,
              color: action.color,
              onTap: action.run,
            ),
        ];
        if (widget.embedded && !isMobilePlatform) {
          return MobilePillTopBar(title: title, actions: pillActions);
        }
        return MobileSubPageTopBar(
          title: title,
          actions: pillActions,
          onBack: () => Navigator.of(context).maybePop(),
        );
      },
      expandedBuilder: (_) => GlassTopBar(
        title: widget.embedded
            ? title
            : Row(
                children: [
                  BackButton(onPressed: () => Navigator.of(context).maybePop()),
                  Expanded(child: title),
                ],
              ),
        actions: [
          for (final action in actions)
            IconButton(
              icon: AppIcon(action.icon, size: 18),
              tooltip: action.label,
              onPressed: action.run,
            ),
        ],
      ),
    );
  }

  void _copyEntries(List<LogEntry> entries, bool zh) {
    Clipboard.setData(
      ClipboardData(text: entries.map(_formatEntry).join('\n')),
    );
    showToast(
      context,
      zh ? '已复制 ${entries.length} 条' : 'Copied ${entries.length} entries',
    );
  }

  void _selectFilter(String category) => setState(() {
    _filter = category;
    _selected.clear();
  });

  Widget _filterBar(ColorScheme scheme, bool zh) {
    if (isMobilePlatform) {
      final heights = _filterHeights(context);
      return SingleChildScrollView(
        key: const ValueKey('log-mobile-filters'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: MobileUi.subPagePaddingH,
          vertical: 4,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: MobileGlassPill(
                  key: const ValueKey('log-mobile-filter-surface'),
                  height: heights.surface,
                  radius: heights.surface / 2,
                  padding: EdgeInsets.zero,
                  child: const SizedBox.shrink(),
                ),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final filter in _filters)
                  Semantics(
                    button: true,
                    selected: _filter == filter,
                    child: Material(
                      type: MaterialType.transparency,
                      child: AppControl(
                        selected: _filter == filter,
                        key: ValueKey('log-mobile-filter-$filter'),
                        borderRadius: BorderRadius.circular(heights.target / 2),
                        onTap: () => _selectFilter(filter),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minWidth: 44,
                            minHeight: heights.target,
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: Text(
                                  _filterLabel(filter, zh),
                                  maxLines: 1,
                                  softWrap: false,
                                  style: _filterStyleOf(context)
                                      .copyWith(color: scheme.onSurface),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    }
    final accent = AppAccentSurface.fromScheme(scheme);
    final highContrast = MediaQuery.highContrastOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: SingleChildScrollView(
        key: const ValueKey('log-desktop-filters'),
        scrollDirection: Axis.horizontal,
        child: MobileGlassPill(
          key: const ValueKey('log-desktop-filter-surface'),
          radius: 24,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          // RawChip paints its Ink on a canvas Material whose fallback color is
          // Theme.canvasColor. Both the native canvas and the Ink must be clear.
          child: Theme(
            data: Theme.of(context).copyWith(canvasColor: Colors.transparent),
            child: Row(
              spacing: 4,
              children: [
                for (final filter in _filters)
                  FilterChip(
                    key: ValueKey('log-desktop-filter-$filter'),
                    label: Text(_filterLabel(filter, zh)),
                    labelStyle: _filterStyleOf(context).copyWith(
                      color: _filter == filter
                          ? accent.foreground
                          : scheme.onSurface,
                    ),
                    selected: _filter == filter,
                    onSelected: (_) => _selectFilter(filter),
                    // ChipTheme.color takes priority over backgroundColor. Resolve
                    // it here so the native chip cannot restore an opaque face on
                    // top of the shared glass surface.
                    color: WidgetStateProperty.resolveWith((states) {
                      if (states.contains(WidgetState.selected)) {
                        return accent.fill;
                      }
                      if (highContrast) return scheme.surfaceContainerHigh;
                      return Colors.transparent;
                    }),
                    side: BorderSide(
                      color: _filter == filter
                          ? accent.border
                          : highContrast
                          ? scheme.outline
                          : Colors.transparent,
                    ),
                    shape: const StadiumBorder(),
                    surfaceTintColor: Colors.transparent,
                    elevation: 0,
                    pressElevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    visualDensity: VisualDensity.compact,
                    showCheckmark: false,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildList(
    List<LogEntry> entries,
    ColorScheme scheme,
    String cardStyle,
    bool zh, {
    required double topInset,
  }) => isMobilePlatform
      ? _buildMobileList(entries, scheme, zh, topInset: topInset)
      : _buildDesktopList(entries, scheme, cardStyle, zh, topInset: topInset);

  /// 移动端日志列表：每条一张独立的小卡片，两行排版 ——
  /// 第一行「分类 · 时间」，第二行消息占满整宽（原先三列挤在一行，
  /// 手机上消息只剩一半宽度、长路径被拆成很多行）。
  /// 不再把整个列表包进一块铺满全屏、顶到顶栏后面的玻璃面板；
  /// 选中态用中性描边，不混入主题色。
  Widget _buildMobileList(
    List<LogEntry> entries,
    ColorScheme scheme,
    bool zh, {
    required double topInset,
  }) {
    final bottom = MediaQuery.paddingOf(context).bottom + 16;
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(
        MobileUi.subPagePaddingH,
        topInset + 4,
        MobileUi.subPagePaddingH,
        bottom,
      ),
      itemCount: entries.length,
      itemBuilder: (_, index) {
        final entry = entries[index];
        final selected = _selected.contains(entry);
        final categoryColor = _categoryColor(entry.category, scheme);
        final surface = selected
            ? scheme.surfaceContainerHigh
            : scheme.surfaceContainerLow;
        return Padding(
          key: ObjectKey(entry),
          padding: const EdgeInsets.only(bottom: 6),
          child: Material(
            color: surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: scheme.onSurface.withValues(
                  alpha: selected ? 0.45 : 0.08,
                ),
                width: selected ? 1.2 : 0.7,
              ),
            ),
            clipBehavior: Clip.none,
            child: AppControl(
              color: surface,
              selected: selected,
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() {
                if (!_selected.add(entry)) _selected.remove(entry);
              }),
              onLongPress: () => _copyEntries([entry], zh),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: categoryColor.withAlpha(36),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            child: Text(
                              _categoryLabel(entry.category, zh),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: categoryColor,
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            _timestamp(entry.timestamp),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontFamily: AppTheme.monoFont,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        if (selected)
                          AppIcon(
                            Icons.check_circle,
                            size: 16,
                            color: scheme.onSurface,
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      entry.message,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        fontFamily: AppTheme.monoFont,
                        color: entry.category == 'error'
                            ? scheme.error
                            : scheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDesktopList(
    List<LogEntry> entries,
    ColorScheme scheme,
    String cardStyle,
    bool zh, {
    required double topInset,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: GlassPanel(
      style: cardStyle,
      radius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(12, topInset + 4, 12, 4),
        itemCount: entries.length,
        itemBuilder: (_, index) {
          final entry = entries[index];
          final selected = _selected.contains(entry);
          final categoryColor = _categoryColor(entry.category, scheme);
          return Padding(
            key: ObjectKey(entry),
            padding: const EdgeInsets.only(bottom: 2),
            child: _desktopLogRow(entry, selected, categoryColor, scheme, zh),
          );
        },
      ),
    ),
  );

  Widget _desktopLogRow(
    LogEntry entry,
    bool selected,
    Color categoryColor,
    ColorScheme scheme,
    bool zh,
  ) {
    final surface = selected
        ? scheme.surfaceContainerHigh
        : scheme.surfaceContainerLow;
    final category = DecoratedBox(
      decoration: BoxDecoration(
        color: categoryColor.withAlpha(30),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Text(
          _categoryLabel(entry.category, zh),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: categoryColor,
          ),
        ),
      ),
    );
    final time = Text(
      _timestamp(entry.timestamp),
      style: TextStyle(
        fontSize: 11,
        fontFamily: AppTheme.monoFont,
        color: scheme.onSurfaceVariant,
      ),
    );
    final message = SelectableText(
      entry.message,
      style: TextStyle(
        fontSize: 12,
        height: 1.4,
        fontFamily: AppTheme.monoFont,
        color: entry.category == 'error' ? scheme.error : scheme.onSurface,
      ),
    );
    final check = ExcludeSemantics(
      child: AppIcon(Icons.check_circle, size: 16, color: scheme.onSurface),
    );
    // AppControl supplies native focus, Enter/Space activation and the same
    // selected semantics as touch rows, without removing text selection/copy.
    return AppControl(
      selected: selected,
      overlay: true,
      borderRadius: BorderRadius.circular(8),
      onTap: () => setState(() {
        if (!_selected.add(entry)) _selected.remove(entry);
      }),
      onLongPress: () => _copyEntries([entry], zh),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? scheme.outline : scheme.outlineVariant,
            width: selected ? 1.2 : 0.7,
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
            if (constraints.maxWidth / scale < 560) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [category, time, if (selected) check],
                  ),
                  const SizedBox(height: 6),
                  message,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                category,
                time,
                Expanded(child: message),
                if (selected) check,
              ],
            );
          },
        ),
      ),
    );
  }

  String _formatEntry(LogEntry entry) =>
      '[${_timestamp(entry.timestamp)}] [${entry.category.toUpperCase()}] ${entry.message}';

  String _timestamp(DateTime time) {
    String twoDigits(int value) => value.toString().padLeft(2, '0');
    final millis = time.millisecond.toString().padLeft(3, '0');
    return '${twoDigits(time.hour)}:${twoDigits(time.minute)}:${twoDigits(time.second)}.$millis';
  }

  Color _categoryColor(String category, ColorScheme scheme) =>
      switch (category) {
        'info' => scheme.sem.info,
        'progress' => scheme.sem.success,
        'ffmpeg' => scheme.tertiary,
        'error' => scheme.sem.danger,
        'trace' => scheme.onSecondaryContainer,
        _ => scheme.sem.neutral,
      };
}
