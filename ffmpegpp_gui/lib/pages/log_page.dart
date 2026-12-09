import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../services/log_view.dart';
import '../theme/app_accent_surface.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_semantic_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive_top_bar.dart';
import '../widgets/animated_popup.dart';
import '../widgets/app_card.dart';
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
  final _actionsKey = GlobalKey();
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
    return Selector<AppState, (int, String, bool)>(
      selector: (_, state) => (
        state.logVersion,
        state.config.language,
        state.config.veryVerboseLogs,
      ),
      builder: (context, key, _) {
        final (_, language, verbose) = key;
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
        final content = LayoutBuilder(
          builder: (context, constraints) {
            // Use the same available-width breakpoint as the top bar. A desktop
            // window can be narrow without being a mobile platform, so platform
            // checks alone would leave the nine-chip filter row visible beside
            // the compact action bubble.
            final compact = AppTopBarLayout.isCompact(context, constraints);
            final filters = compact ? null : _filterBar(scheme, zh);
            final topInset = compact
                ? ImmersiveTopBar.insetOf(context) +
                      (_searching ? _searchBarExtent(context) : 0)
                : 0.0;
            final results = groups.isEmpty
                ? _emptyState(scheme, zh, verbose: verbose, topInset: topInset)
                : _buildList(groups, scheme, zh, topInset: topInset);
            final animatedResults = MediaQuery.disableAnimationsOf(context)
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
            final list = _readingSurface(animatedResults, scheme);
            return Scaffold(
              backgroundColor: Colors.transparent,
              body: compact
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
          },
        );
        if (widget.embedded) return content;
        return withWallpaper(context, WindowChrome(child: content));
      },
    );
  }

  Widget _readingSurface(Widget child, ColorScheme scheme) {
    final safe = MediaQuery.paddingOf(context);
    final base = AppDesignTokens.glassReadingBase(scheme, scheme.surface);
    // One lightweight film protects dense body/metadata text over any wallpaper.
    // AppCard owns optics, clipping and accessibility; rows add no filters.
    final film = base.withAlpha(
      AppDesignTokens.glassReadingAlpha(scheme, base),
    );
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            (isMobilePlatform ? MobileUi.subPagePaddingH : 12) + safe.left,
            4,
            (isMobilePlatform ? MobileUi.subPagePaddingH : 12) + safe.right,
            safe.bottom + 16,
          ),
          child: AppCard(
            key: const ValueKey('log-reading-surface'),
            style: SurfaceStyle.liquid,
            child: ColoredBox(
              key: const ValueKey('log-reading-wash'),
              color: film,
              child: child,
            ),
          ),
        ),
      ),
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
    final compactTitle = Text(
      _selectionMode
          ? (zh ? '已选 ${selection.length} 条' : '${selection.length} selected')
          : _filter == 'all'
          ? (zh ? '日志' : 'Logs')
          : '${zh ? '日志' : 'Logs'} · ${_filterLabel(_filter, zh)}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final expandedTitle = Row(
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
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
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
        final menu = KeyedSubtree(
          key: const ValueKey('log-actions'),
          child: MobileGlassPillAction(
            key: _actionsKey,
            icon: Icons.more_horiz,
            tooltip: zh ? '日志操作' : 'Log actions',
            color: scheme.onSurface,
            onTap: () {
              final triggerContext = _actionsKey.currentContext;
              if (triggerContext != null) {
                _showLogMenu(triggerContext, actions, zh);
              }
            },
          ),
        );
        if (widget.embedded && !isMobilePlatform) {
          return MobilePillTopBar(title: compactTitle, actions: [menu]);
        }
        return MobileSubPageTopBar(
          title: compactTitle,
          actions: [menu],
          onBack: () => Navigator.of(context).maybePop(),
        );
      },
      expandedBuilder: (_) => GlassTopBar(
        title: widget.embedded
            ? expandedTitle
            : Row(
                children: [
                  BackButton(onPressed: () => Navigator.of(context).maybePop()),
                  Expanded(child: expandedTitle),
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
    bool zh, {
    required double topInset,
  }) {
    final mobile = isMobilePlatform;
    final list = ListView.builder(
      key: const ValueKey('log-list'),
      controller: _scrollController,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(4, topInset + 4, 4, 12),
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
        return Column(
          key: ObjectKey(group.first),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            LogRecordCard(
              group: group,
              categoryLabel: _categoryLabel(group.latest.category, zh),
              categoryColor: _categoryColor(group.latest.category, scheme),
              selected: selected,
              selectionMode: _selectionMode,
              partiallySelected:
                  !selected && group.entries.any(_selected.contains),
              compact: mobile,
              zh: zh,
              fontFamily: AppTheme.monoFont,
              onSelect: () => _toggleGroupSelection(group),
              onDetails: () => _showDetails(group, zh),
              onCopy: () => _copyEntries(group.entries, zh),
            ),
            if (group.count > 1)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 8),
                child: Text(
                  logGroupTimeRange(group, zh: zh),
                  key: const ValueKey('log-group-time-range'),
                  style: TextStyle(
                    fontFamily: AppTheme.monoFont,
                    fontSize: 12,
                    height: 1.4,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        );
      },
    );
    return list;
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

  void _showDetails(LogEntryGroup group, bool zh) {
    _searchFocus.unfocus();
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxWidth: 860,
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (sheetContext) => GlassPanel(
        key: const ValueKey('log-details-surface'),
        radius: 24,
        child: Column(
          mainAxisSize: MainAxisSize.min,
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
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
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
