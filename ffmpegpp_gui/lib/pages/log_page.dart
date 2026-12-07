import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../services/log_view.dart';
import '../theme/app_accent_surface.dart';
import '../theme/app_control_style.dart';
import '../theme/app_semantic_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive_top_bar.dart';
import '../widgets/animated_popup.dart';
import '../widgets/app_icon.dart';
import '../widgets/app_search_field.dart';
import '../widgets/glass_panel.dart';
import '../widgets/log_filter_group.dart';
import '../widgets/log_record_card.dart';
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
    'error',
    'warn',
    'info',
    'ffmpeg',
    'progress',
    'trace',
    'audit',
    'general',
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

  final Set<LogEntry> _selected = {};
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  final _scrollController = ScrollController();
  String _filter = 'all';
  bool _searching = false;
  bool _mergeRepeated = true;
  bool _selectionMode = false;

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  double _searchBarExtent(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(
        text: 'Ag 日志',
        style: (Theme.of(context).textTheme.bodyLarge ?? const TextStyle())
            .copyWith(fontSize: 13, height: 1.5),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final extent = math.max(48.0, painter.height + 24) + 16;
    painter.dispose();
    return extent;
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _searchController.clear();
        _searchFocus.unfocus();
      }
    });
    if (_searching) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searching) _searchFocus.requestFocus();
      });
    }
  }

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
    return Selector<AppState, (int, String, String, bool)>(
      selector: (_, state) => (
        state.logVersion,
        state.config.language,
        state.config.cardStyle,
        state.config.veryVerboseLogs,
      ),
      builder: (context, key, _) {
        final (_, language, cardStyle, verbose) = key;
        final entries = context.read<AppState>().logEntries;
        final scheme = Theme.of(context).colorScheme;
        final zh = language == 'zh';
        // Group raw events before applying search and category filters.
        final groups = <LogEntryGroup>[
          for (final group in groupLogEntries(entries, merge: _mergeRepeated))
            if ((_filter == 'all' || group.latest.category == _filter) &&
                group.entries.any(
                  (e) => logEntryMatches(e, _searchController.text),
                ))
              LogEntryGroup(
                group.entries.where(
                  (e) => logEntryMatches(e, _searchController.text),
                ),
              ),
        ];
        // Interleaved groups follow their latest occurrence. Copy and selection
        // still follow raw chronology, including records hidden inside a group.
        final visible = groups.expand((group) => group.entries).toSet();
        final filtered = entries.where(visible.contains).toList();
        final selection = filtered.where(_selected.contains).toList();
        // Eviction must never transfer selection to a different log record.
        _selected.retainAll(selection);
        final toolbar = _toolbar(
          scheme,
          filtered,
          selection,
          groups.length,
          zh,
        );
        final filters = isMobilePlatform ? null : _filterBar(scheme, zh);
        final topInset = isMobilePlatform
            ? ImmersiveTopBar.insetOf(context) +
                  (_searching ? _searchBarExtent(context) : 0)
            : 0.0;
        final results = groups.isEmpty
            ? _emptyState(scheme, zh, verbose: verbose, topInset: topInset)
            : _buildList(groups, scheme, cardStyle, zh, topInset: topInset);
        final list = MediaQuery.disableAnimationsOf(context)
            ? results
            : TweenAnimationBuilder<double>(
                key: ValueKey('log-results-$_filter'),
                tween: Tween(begin: 6, end: 0),
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                // Keep glass sampling in the scene; fading this subtree would
                // introduce an offscreen buffer around its backdrop filters.
                builder: (_, offset, child) => Transform.translate(
                  offset: Offset(0, offset),
                  child: child,
                ),
                child: results,
              );
        final content = Scaffold(
          backgroundColor: Colors.transparent,
          body: isMobilePlatform
              ? ImmersiveTopBar(
                  bar: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [toolbar, if (_searching) _searchBar(zh)],
                  ),
                  child: list,
                )
              : Column(
                  children: [
                    toolbar,
                    if (_searching) _searchBar(zh),
                    ?filters,
                    Expanded(child: list),
                  ],
                ),
        );
        if (widget.embedded) return content;
        return withWallpaper(context, WindowChrome(child: content));
      },
    );
  }

  Widget _searchBar(bool zh) => SizedBox(
    height: _searchBarExtent(context),
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        MediaQuery.paddingOf(context).left + 16,
        8,
        MediaQuery.paddingOf(context).right + 16,
        8,
      ),
      child: Center(
        child: AppSearchField(
          fieldKey: const ValueKey('log-search'),
          controller: _searchController,
          focusNode: _searchFocus,
          hint: zh ? '搜索日志内容或来源' : 'Search message or source',
          clearLabel: zh ? '清除搜索' : 'Clear search',
          onChanged: (_) => setState(() {}),
          onClear: () => setState(_searchController.clear),
        ),
      ),
    ),
  );

  Widget _emptyState(
    ColorScheme scheme,
    bool zh, {
    required bool verbose,
    required double topInset,
  }) {
    final query = _searchController.text.trim();
    final message = query.isNotEmpty
        ? (zh ? '没有匹配的日志' : 'No matching logs')
        : _filter == 'trace' && !verbose
        ? (zh
              ? '在设置中开启“非常详细的日志”后，诊断信息会显示在这里'
              : 'Enable Very verbose logs in Settings to see diagnostics here')
        : (zh ? '暂无日志' : 'No logs yet');
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: EdgeInsets.only(top: topInset),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(0, constraints.maxHeight - topInset),
            minWidth: constraints.maxWidth,
          ),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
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
    int groupCount,
    bool zh,
  ) {
    final title = isMobilePlatform
        ? Text(
            _selectionMode
                ? (zh
                      ? '已选 ${selection.length} 条'
                      : '${selection.length} selected')
                : _filter == 'all'
                ? (zh ? '日志' : 'Logs')
                : '${zh ? '日志' : 'Logs'} · ${_filterLabel(_filter, zh)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          )
        : Row(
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
                  _selectionMode
                      ? (zh
                            ? '已选 ${selection.length} 条'
                            : '${selection.length} selected')
                      : _mergeRepeated && groupCount != filtered.length
                      ? (zh
                            ? '$groupCount 组 · ${filtered.length} 条'
                            : '$groupCount / ${filtered.length}')
                      : '${filtered.length} ${zh ? '条' : 'entries'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          );
    final actions = <({IconData icon, String label, VoidCallback? run})>[
      (
        icon: Icons.search,
        label: _searching
            ? (zh ? '关闭搜索' : 'Close search')
            : (zh ? '搜索日志' : 'Search logs'),
        run: _toggleSearch,
      ),
      (
        icon: _mergeRepeated ? Icons.unfold_more : Icons.compress,
        label: _mergeRepeated
            ? (zh ? '显示逐条日志' : 'Show individual logs')
            : (zh ? '合并重复日志' : 'Merge repeated logs'),
        run: () => setState(() => _mergeRepeated = !_mergeRepeated),
      ),
      (
        icon: _selectionMode ? Icons.close : Icons.checklist,
        label: _selectionMode
            ? (zh ? '退出选择模式' : 'Exit selection mode')
            : (zh ? '选择日志' : 'Select logs'),
        run: () => setState(() {
          _selectionMode = !_selectionMode;
          if (!_selectionMode) _selected.clear();
        }),
      ),
      if (_selectionMode && selection.isNotEmpty) ...[
        (
          icon: Icons.copy,
          label: zh ? '复制选中' : 'Copy selected',
          run: () => _copyEntries(selection, zh),
        ),
        (
          icon: Icons.deselect,
          label: zh ? '取消选择' : 'Clear selection',
          run: () => setState(_selected.clear),
        ),
      ],
      (
        icon: Icons.copy_all,
        label: _filter != 'all' || _searchController.text.trim().isNotEmpty
            ? (zh ? '复制筛选结果' : 'Copy filtered logs')
            : (zh ? '复制全部' : 'Copy all'),
        run: filtered.isEmpty ? null : () => _copyEntries(filtered, zh),
      ),
      (
        icon: Icons.vertical_align_bottom,
        label: zh ? '跳到最新日志' : 'Jump to latest',
        run: filtered.isEmpty ? null : _jumpToLatest,
      ),
      (
        icon: Icons.delete_outline,
        label: zh ? '清空全部日志' : 'Clear all logs',
        run: context.read<AppState>().logEntries.isEmpty
            ? null
            : () {
                setState(() {
                  _selected.clear();
                  _selectionMode = false;
                });
                context.read<AppState>().clearLogs();
              },
      ),
    ];
    return AdaptiveTopBar(
      compactBuilder: (_) {
        // Filters expand inside the anchored menu, sharing its material and
        // scroll area with the other actions.
        final menu = Builder(
          builder: (triggerContext) => IconButton(
            key: const ValueKey('log-actions'),
            tooltip: zh ? '日志操作' : 'Log actions',
            icon: AppIcon(Icons.more_horiz, color: scheme.onSurface),
            onPressed: () => _showLogMenu(triggerContext, actions, zh),
          ),
        );
        if (widget.embedded && !isMobilePlatform) {
          return MobilePillTopBar(title: title, actions: [menu]);
        }
        return MobileSubPageTopBar(
          title: title,
          actions: [menu],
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

  void _jumpToLatest() {
    if (!_scrollController.hasClients) return;
    final end = _scrollController.position.maxScrollExtent;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scrollController.jumpTo(end);
    } else {
      _scrollController.animateTo(
        end,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _copyEntries(List<LogEntry> entries, bool zh) async {
    try {
      await Clipboard.setData(
        ClipboardData(text: entries.map(formatLogEntry).join('\n')),
      );
      if (!mounted) return;
      showToast(
        context,
        zh
            ? '已复制 ${entries.length} 条原始日志'
            : 'Copied ${entries.length} original entries',
      );
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          zh ? '复制失败，请重试' : 'Copy failed. Please retry.',
          type: ToastType.error,
        );
      }
    }
  }

  void _selectFilter(String category) => setState(() {
    _filter = category;
    _selected.clear();
  });

  Future<void> _showLogMenu(
    BuildContext triggerContext,
    List<({IconData icon, String label, VoidCallback? run})> actions,
    bool zh,
  ) async {
    _searchFocus.unfocus();
    final box = triggerContext.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final media = MediaQuery.of(context);
    final entries = context.read<AppState>().logEntries;
    final counts = <String, int>{'all': entries.length};
    for (final entry in entries) {
      counts.update(entry.category, (value) => value + 1, ifAbsent: () => 1);
    }
    final width = math.min(
      280.0,
      media.size.width - media.padding.horizontal - 16,
    );
    final bottom =
        media.size.height -
        math.max(media.padding.bottom, media.viewInsets.bottom) -
        8;
    final selected = await showAnimatedMenu<VoidCallback>(
      context: context,
      sourceRect: rect,
      position: Offset(
        Directionality.of(context) == TextDirection.rtl
            ? rect.left
            : rect.right,
        rect.bottom + 4,
      ),
      width: width,
      constraints: BoxConstraints(
        maxWidth: width,
        maxHeight: math.max(48, bottom - rect.bottom - 4),
      ),
      items: [
        AnimatedMenuEntry(
          height: 0,
          child: LogFilterGroup(
            zh: zh,
            selected: _filter,
            options: [
              for (final filter in _filters)
                (
                  category: filter,
                  label: _filterLabel(filter, zh),
                  count: counts[filter] ?? 0,
                ),
            ],
            onSelected: (menuContext, filter) =>
                Navigator.of(menuContext)
                    .pop<VoidCallback>(() => _selectFilter(filter)),
          ),
        ),
        const AnimatedMenuEntry.divider(),
        // Each menu item retains its own callback while live logs rebuild the
        // underlying page and may evict the current selection.
        for (final action in actions)
          AnimatedMenuEntry(
            height: 48,
            value: action.run,
            child: Row(
              children: [
                ExcludeSemantics(child: AppIcon(action.icon, size: 18)),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    action.label,
                    style: TextStyle(
                      fontSize: 13,
                      color: action.run == null
                          ? Theme.of(context).disabledColor
                          : Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    if (mounted) selected?.call();
  }

  Widget _filterBar(ColorScheme scheme, bool zh) {
    final accent = AppAccentSurface.of(context);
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
    List<LogEntryGroup> groups,
    ColorScheme scheme,
    String cardStyle,
    bool zh, {
    required double topInset,
  }) {
    final mobile = isMobilePlatform;
    final safe = MediaQuery.paddingOf(context);
    final list = ListView.builder(
      key: const ValueKey('log-list'),
      controller: _scrollController,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        (mobile ? MobileUi.subPagePaddingH : 12) + safe.left,
        topInset + 4,
        (mobile ? MobileUi.subPagePaddingH : 12) + safe.right,
        safe.bottom + 16,
      ),
      itemCount: groups.length,
      findChildIndexCallback: (key) {
        if (key is! ObjectKey) return null;
        final index = groups.indexWhere(
          (group) => identical(group.first, key.value),
        );
        return index < 0 ? null : index;
      },
      itemBuilder: (_, index) {
        final group = groups[index];
        final selected =
            _selectionMode && group.entries.every(_selected.contains);
        return Padding(
          key: ObjectKey(group.first),
          padding: const EdgeInsets.only(bottom: 8),
          child: !mobile
              ? _desktopLogRow(group, selected, scheme, zh)
              : LogRecordCard(
                  style: cardStyle,
                  group: group,
                  categoryLabel: _categoryLabel(group.latest.category, zh),
                  categoryColor: _categoryColor(group.latest.category, scheme),
                  selected: selected,
                  selectionMode: _selectionMode,
                  partiallySelected:
                      !selected && group.entries.any(_selected.contains),
                  compact: mobile,
                  zh: zh,
                  onSelect: () => _toggleGroupSelection(group),
                  onDetails: () => _showDetails(group, zh),
                  onCopy: () => _copyEntries(group.entries, zh),
                ),
        );
      },
    );
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1200),
        child: mobile
            ? list
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: GlassPanel(
                  radius: 16,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 8,
                  ),
                  child: list,
                ),
              ),
      ),
    );
  }

  void _toggleGroupSelection(LogEntryGroup group) {
    if (!_selectionMode) return;
    setState(() {
      if (group.entries.every(_selected.contains)) {
        _selected.removeAll(group.entries);
      } else {
        _selected.addAll(group.entries);
      }
    });
  }

  Widget _desktopLogRow(
    LogEntryGroup group,
    bool selected,
    ColorScheme scheme,
    bool zh,
  ) {
    final entry = group.latest;
    final color = _categoryColor(entry.category, scheme);
    final metadata = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Text(
              _categoryLabel(entry.category, zh),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ),
        Tooltip(
          message: group.count > 1
              ? '${group.first.timestamp.toIso8601String()} – ${entry.timestamp.toIso8601String()}'
              : entry.timestamp.toIso8601String(),
          child: Text(
            logTimestamp(entry.timestamp),
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ),
        if (group.count > 1)
          Text(
            zh ? '${group.count} 条合并' : '${group.count} grouped',
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        if (entry.source != null)
          Text(
            entry.source!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
      ],
    );
    final message = Text(
      entry.message,
      maxLines: 8,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12,
        height: 1.4,
        fontFamily: AppTheme.monoFont,
        color: entry.category == 'error' ? scheme.error : scheme.onSurface,
      ),
    );
    return AppControl(
      selected: selected,
      overlay: true,
      onTap: _selectionMode
          ? () => _toggleGroupSelection(group)
          : () => _showDetails(group, zh),
      onSecondaryTap: () => _copyEntries(group.entries, zh),
      onLongPress: () => _copyEntries(group.entries, zh),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 4, 4),
        decoration: BoxDecoration(
          color: selected
              ? scheme.surfaceContainerHigh
              : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? scheme.outline : scheme.outlineVariant,
            width: selected ? 1.2 : 0.7,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final scale =
                        MediaQuery.textScalerOf(context).scale(12) / 12;
                    if (constraints.maxWidth / scale < 760) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          metadata,
                          const SizedBox(height: 6),
                          message,
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Flexible(flex: 3, child: metadata),
                        const SizedBox(width: 12),
                        Expanded(flex: 7, child: message),
                      ],
                    );
                  },
                ),
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: zh ? '查看完整日志' : 'View full log',
                  onPressed: () => _showDetails(group, zh),
                  icon: const AppIcon(Icons.open_in_new, size: 18),
                ),
                if (_selectionMode)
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
                            : group.entries.any(_selected.contains)
                            ? null
                            : false,
                        tristate: true,
                        onChanged: (_) => _toggleGroupSelection(group),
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

  void _showDetails(LogEntryGroup group, bool zh) {
    _searchFocus.unfocus();
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 800),
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: 0.85,
        child: GlassPanel(
          key: const ValueKey('log-details-surface'),
          radius: 24,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        zh
                            ? '日志详情 · ${group.count} 条'
                            : 'Log details · ${group.count}',
                        style: Theme.of(sheetContext).textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: zh ? '复制原始日志' : 'Copy original logs',
                      onPressed: () => _copyEntries(group.entries, zh),
                      icon: const AppIcon(Icons.copy),
                    ),
                    IconButton(
                      tooltip: zh ? '关闭详情' : 'Close details',
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const AppIcon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.separated(
                  key: const ValueKey('log-details-list'),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    16,
                    16,
                    MediaQuery.paddingOf(sheetContext).bottom + 16,
                  ),
                  itemCount: group.count,
                  separatorBuilder: (_, _) => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Divider(height: 1),
                  ),
                  itemBuilder: (_, index) => SelectableText(
                    formatLogEntry(group.entries[index]),
                    style: TextStyle(
                      fontFamily: AppTheme.monoFont,
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color _categoryColor(String category, ColorScheme scheme) =>
      switch (category) {
        'info' => scheme.sem.info,
        'progress' => scheme.sem.success,
        'ffmpeg' => scheme.tertiary,
        'error' => scheme.sem.danger,
        'warn' => scheme.sem.warning,
        'audit' => scheme.tertiary,
        'trace' => scheme.onSecondaryContainer,
        _ => scheme.sem.neutral,
      };
}
