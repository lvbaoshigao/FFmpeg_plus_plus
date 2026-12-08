import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/app_accent_surface.dart';
import '../theme/app_control_style.dart';
import '../theme/app_interaction_motion.dart';
import 'app_icon.dart';
import 'mobile_glass_pill.dart';

/// Desktop library modes share one continuous, full-width pill surface.
class ConfigLibraryModeSelector extends StatelessWidget {
  const ConfigLibraryModeSelector({
    super.key,
    required this.selectedIndex,
    required this.nodeCount,
    required this.quickCount,
    required this.onSelected,
    this.zh = true,
    this.margin = const EdgeInsets.fromLTRB(16, 12, 16, 6),
  });

  final int selectedIndex;
  final int nodeCount;
  final int quickCount;
  final ValueChanged<int> onSelected;
  final bool zh;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = AppAccentSurface.of(context);
    final index = selectedIndex.clamp(0, 1);
    final labels = [zh ? '节点编辑器' : 'Node Editor', zh ? '快速模式' : 'Quick Mode'];
    final counts = [nodeCount, quickCount];
    final icons = [Icons.account_tree_outlined, Icons.bolt_outlined];
    final height = math.max(
      44.0,
      MediaQuery.textScalerOf(context).scale(16) + 24,
    );
    return Padding(
      padding: margin,
      child: SizedBox(
        width: double.infinity,
        child: MobileGlassPill(
          key: const ValueKey('config-library-mode-pill'),
          radius: 999,
          padding: const EdgeInsets.all(4),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final segmentWidth = constraints.maxWidth / 2;
              return SizedBox(
                height: height,
                child: Stack(
                  children: [
                    AppInteractionTransition(
                      value: index.toDouble(),
                      spring: AppInteractionMotion.selectionSpring,
                      child: const IgnorePointer(
                        child: AppControlSurface(
                          selected: true,
                          shape: StadiumBorder(),
                          child: SizedBox.expand(),
                        ),
                      ),
                      builder: (context, position, child) =>
                          PositionedDirectional(
                            start: position.clamp(0.0, 1.0) * segmentWidth,
                            top: 0,
                            bottom: 0,
                            width: segmentWidth,
                            child: child!,
                          ),
                    ),
                    Row(
                      children: [
                        for (var i = 0; i < 2; i++)
                          Expanded(
                            child: Semantics(
                              selected: i == index,
                              inMutuallyExclusiveGroup: true,
                              label: '${labels[i]}, ${counts[i]}',
                              button: true,
                              onTap: () => onSelected(i),
                              excludeSemantics: true,
                              child: Tooltip(
                                message: '${labels[i]} · ${counts[i]}',
                                child: AppControl(
                                  key: ValueKey('config-library-mode-$i'),
                                  overlay: true,
                                  excludeFromSemantics: true,
                                  customBorder: const StadiumBorder(),
                                  onTap: () => onSelected(i),
                                  child: SizedBox(
                                    height: height,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          AppIcon(
                                            icons[i],
                                            size: 18,
                                            color: i == index
                                                ? accent.foreground
                                                : scheme.onSurfaceVariant,
                                          ),
                                          const SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              labels[i],
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: i == index
                                                    ? FontWeight.w600
                                                    : FontWeight.w500,
                                                color: i == index
                                                    ? accent.foreground
                                                    : scheme.onSurfaceVariant,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              '${counts[i]}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: i == index
                                                    ? accent.foreground
                                                    : scheme.onSurfaceVariant,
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
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
