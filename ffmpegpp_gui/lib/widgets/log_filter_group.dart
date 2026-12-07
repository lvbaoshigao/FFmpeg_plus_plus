import 'package:material_ui/material_ui.dart';

import '../theme/app_control_style.dart';
import 'app_icon.dart';

/// An inline disclosure inside the existing anchored action menu.
class LogFilterGroup extends StatefulWidget {
  const LogFilterGroup({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.zh = true,
  });

  final List<({String category, String label, int count})> options;
  final String selected;
  final void Function(BuildContext, String) onSelected;
  final bool zh;

  @override
  State<LogFilterGroup> createState() => _LogFilterGroupState();
}

class _LogFilterGroupState extends State<LogFilterGroup> {
  bool _expanded = false;
  final _headerFocus = FocusNode(debugLabel: 'Log filters');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _headerFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _headerFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    const duration = Duration(milliseconds: 180);
    final options = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_expanded) ...[
          Divider(height: 1, color: scheme.outlineVariant),
          Column(
            key: const ValueKey('log-filter-options'),
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in widget.options)
                Semantics(
                  selected: widget.selected == option.category,
                  inMutuallyExclusiveGroup: true,
                  child: AppControl(
                    key: ValueKey('log-filter-option-${option.category}'),
                    onTap: () => widget.onSelected(context, option.category),
                    borderRadius: BorderRadius.circular(8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                option.label,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              '${option.count}',
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 18,
                              child: widget.selected == option.category
                                  ? const ExcludeSemantics(
                                      child: AppIcon(Icons.check, size: 18),
                                    )
                                  : null,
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
      ],
    );
    return FocusTraversalGroup(
      policy: WidgetOrderTraversalPolicy(),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: _expanded ? Border.all(color: scheme.outlineVariant) : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MergeSemantics(
              key: const ValueKey('log-filter-toggle'),
              child: Semantics(
                button: true,
                expanded: _expanded,
                child: AppControl(
                  focusNode: _headerFocus,
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    setState(() => _expanded = !_expanded);
                    if (!_expanded) _headerFocus.requestFocus();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 12,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 24),
                      child: Row(
                        children: [
                          const ExcludeSemantics(
                            child: AppIcon(Icons.filter_alt_outlined, size: 18),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              widget.zh ? '筛选日志' : 'Filter logs',
                              style: TextStyle(
                                fontSize: 13,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ExcludeSemantics(
                            child: reducedMotion
                                ? RotatedBox(
                                    quarterTurns: _expanded ? 2 : 0,
                                    child: const AppIcon(
                                      Icons.expand_more,
                                      size: 18,
                                    ),
                                  )
                                : AnimatedRotation(
                                    turns: _expanded ? 0.5 : 0,
                                    duration: duration,
                                    curve: Curves.easeOutCubic,
                                    child: const AppIcon(
                                      Icons.expand_more,
                                      size: 18,
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (reducedMotion)
              options
            else
              AnimatedSize(
                duration: duration,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: options,
              ),
          ],
        ),
      ),
    );
  }
}
