import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassAccessibilityData;
import 'package:material_ui/material_ui.dart';

import '../models/node_picker_options.dart';
import '../platform/app_platform.dart';
import '../theme/app_accent_surface.dart';
import '../theme/app_control_style.dart';
import '../theme/app_surface_style.dart';

/// Compact, exclusive categories shared by the editor's element panels.
/// Categories share the active control material and selection treatment.
class NodeCategoryFilter extends StatelessWidget {
  const NodeCategoryFilter({
    super.key,
    required this.categories,
    required this.value,
    required this.onChanged,
    required this.isZh,
    this.dense = true,
    this.keyPrefix = 'node-picker-category',
  });

  final List<NodePickerCategory> categories;
  final NodePickerCategory value;
  final ValueChanged<NodePickerCategory> onChanged;
  final bool isZh;
  final bool dense;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final highContrast = MediaQuery.highContrastOf(context);
    final glass =
        AppSurfaceTheme.of(context).isTranslucent &&
        !highContrast &&
        !GlassAccessibilityData.of(context).reduceTransparency;
    final accent = AppAccentSurface.fromScheme(scheme, glass: glass);
    return FocusTraversalGroup(
      child: LayoutBuilder(
        builder: (context, constraints) => Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final category in categories)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                child: Tooltip(
                  message: nodePickerCategoryLabel(category, isZh: isZh),
                  excludeFromSemantics: true,
                  child: ChoiceChip(
                    key: ValueKey('$keyPrefix-${category.name}'),
                    label: ConstrainedBox(
                      // Account for chip padding in the initial text layout so
                      // long labels can grow vertically even in a narrow pane.
                      constraints: BoxConstraints(
                        maxWidth: (constraints.maxWidth - (dense ? 20 : 24))
                            .clamp(0.0, double.infinity)
                            .toDouble(),
                      ),
                      child: Text(
                        nodePickerCategoryLabel(category, isZh: isZh),
                        textAlign: TextAlign.center,
                        softWrap: true,
                      ),
                    ),
                    selected: value == category,
                    onSelected: (_) => onChanged(category),
                    // The border and tint convey selection without adding a
                    // checkmark that changes widths and reflows adjacent chips.
                    showCheckmark: false,
                    labelStyle: TextStyle(
                      fontSize: dense ? 12 : 13,
                      fontWeight: FontWeight.w500,
                      color: value == category || highContrast
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant,
                    ),
                    color: WidgetStateProperty.resolveWith((states) {
                      var tint = 0.0;
                      if (states.contains(WidgetState.pressed)) {
                        tint += 0.08;
                      } else if (states.contains(WidgetState.hovered)) {
                        tint += 0.04;
                      }
                      return Color.alphaBlend(
                        scheme.onSurface.withValues(alpha: tint),
                        AppControlStyle.surface(
                          scheme,
                          selected: states.contains(WidgetState.selected),
                          glass: glass,
                        ),
                      );
                    }),
                    side: WidgetStateBorderSide.resolveWith((states) {
                      final focused = states.contains(WidgetState.focused);
                      return BorderSide(
                        color: focused
                            ? scheme.primary
                            : highContrast
                            ? scheme.onSurface
                            : states.contains(WidgetState.selected)
                            ? accent.border
                            : scheme.outline.withValues(alpha: 0.32),
                        // Ink includes the border in its layout padding. Keep
                        // the width stable as selection and focus move between
                        // categories so their neighbours never reflow.
                        width: 1.5,
                      );
                    }),
                    shape: AppControlStyle.chipShape(scheme, glass: glass),
                    padding: EdgeInsets.symmetric(
                      horizontal: dense ? 10 : 12,
                      vertical: 4,
                    ),
                    labelPadding: EdgeInsets.zero,
                    visualDensity: VisualDensity.standard,
                    materialTapTargetSize: dense && !isMobilePlatform
                        ? MaterialTapTargetSize.shrinkWrap
                        : MaterialTapTargetSize.padded,
                    elevation: 0,
                    pressElevation: 0,
                    shadowColor: Colors.transparent,
                    selectedShadowColor: Colors.transparent,
                    surfaceTintColor: Colors.transparent,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
