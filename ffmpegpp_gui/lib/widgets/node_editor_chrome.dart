import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';

import '../theme/app_control_style.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_surface_style.dart';
import 'glass_panel.dart';
import 'selection_highlight.dart';

/// Editor-only chrome. Keep the contents mounted while a window or section is
/// collapsed so drafts, scroll positions and focused editors survive restoring.
class NodeEditorPanelFrame extends StatefulWidget {
  const NodeEditorPanelFrame({
    super.key,
    required this.header,
    required this.child,
    this.collapsed = false,
    this.headerHeight = 48,
  });

  final Widget header;
  final Widget child;
  final bool collapsed;
  final double headerHeight;

  @override
  State<NodeEditorPanelFrame> createState() => _NodeEditorPanelFrameState();
}

class _NodeEditorPanelFrameState extends State<NodeEditorPanelFrame> {
  Size _expandedBody = const Size(360, 480);

  @override
  Widget build(BuildContext context) => GlassPanel(
    radius: 20,
    blur: 12,
    padding: EdgeInsets.zero,
    child: LayoutBuilder(
      builder: (context, constraints) {
        // Glass materials can inset their border by a fractional logical pixel.
        final headerHeight = math.min(
          widget.headerHeight,
          constraints.maxHeight,
        );
        if (!widget.collapsed) {
          _expandedBody = Size(
            constraints.maxWidth,
            math.max(0, constraints.maxHeight - headerHeight),
          );
        }
        return Column(
          children: [
            SizedBox(height: headerHeight, child: widget.header),
            Expanded(
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  minWidth: _expandedBody.width,
                  maxWidth: _expandedBody.width,
                  minHeight: _expandedBody.height,
                  maxHeight: _expandedBody.height,
                  child: Visibility(
                    visible: !widget.collapsed,
                    maintainState: true,
                    child: ExcludeFocus(
                      excluding: widget.collapsed,
                      child: widget.child,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// Search shares the application input material beside floating editor chrome.
/// The field has no fixed height, so Dynamic Type can enlarge it without
/// clipping the text; the clear action keeps its own labeled keyboard target.
class NodeEditorSearchField extends StatelessWidget {
  const NodeEditorSearchField({
    super.key,
    this.fieldKey,
    required this.controller,
    required this.label,
    required this.hintText,
    required this.clearLabel,
    required this.onChanged,
    required this.onClear,
    this.dense = false,
  });

  final Key? fieldKey;
  final TextEditingController controller;
  final String label;
  final String hintText;
  final String clearLabel;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final target = dense ? 32.0 : AppDesignTokens.minimumTouchTarget;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppDesignTokens.controlRadius),
      borderSide: BorderSide(
        color: AppDesignTokens.separator(
          scheme.brightness,
          highContrast: MediaQuery.highContrastOf(context),
        ),
      ),
    );
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => TextField(
        key: fieldKey,
        controller: controller,
        textInputAction: TextInputAction.search,
        style: TextStyle(fontSize: dense ? 13 : 17, color: scheme.onSurface),
        decoration: InputDecoration(
          isDense: dense,
          filled: true,
          labelText: label,
          hintText: hintText,
          hintStyle: TextStyle(color: scheme.onSurfaceVariant),
          prefixIcon: Icon(
            Icons.search,
            size: dense ? 18 : 20,
            color: scheme.onSurfaceVariant,
          ),
          prefixIconConstraints: BoxConstraints(
            minWidth: target,
            minHeight: target,
          ),
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(
                  tooltip: clearLabel,
                  onPressed: onClear,
                  icon: const Icon(Icons.close, size: 18),
                  style: IconButton.styleFrom(
                    minimumSize: Size.square(target),
                    padding: const EdgeInsets.all(6),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
          suffixIconConstraints: BoxConstraints(
            minWidth: target,
            minHeight: target,
          ),
          contentPadding: EdgeInsets.symmetric(
            horizontal: AppDesignTokens.spacing12,
            vertical: dense ? 10 : 14,
          ),
          border: border,
          enabledBorder: border,
          focusedBorder: border.copyWith(
            borderSide: BorderSide(color: scheme.primary, width: 2),
          ),
        ),
        onChanged: onChanged,
      ),
    );
  }
}

/// A consistently sized editor action. Nullable [selected] distinguishes an
/// ordinary action from a toggle, including its unselected accessibility state.
class NodeEditorToolButton extends StatelessWidget {
  const NodeEditorToolButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected,
    this.color,
    this.dimension = AppDesignTokens.minimumTouchTarget,
    this.iconSize = 20,
    this.radius = 20,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool? selected;
  final Color? color;
  final double dimension;
  final double iconSize;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MergeSemantics(
      child: Semantics(
        toggled: selected,
        child: SizedBox.square(
          dimension: dimension,
          child: Stack(
            children: [
              if (selected == true)
                Positioned.fill(
                  // The face leaves a 2px gutter inside the original hit target.
                  // Its radius follows the inset of the surrounding tool rail.
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: SelectionHighlight(radius: math.max(0, radius - 2)),
                  ),
                ),
              IconButton(
                tooltip: label,
                onPressed: onPressed,
                icon: Icon(icon, size: iconSize),
                style: IconButton.styleFrom(
                  foregroundColor: selected == true
                      ? (color ?? scheme.onSurface)
                      : scheme.onSurfaceVariant,
                  backgroundColor: Colors.transparent,
                  animationDuration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : null,
                  minimumSize: Size.square(dimension),
                  maximumSize: Size.square(dimension),
                  padding: EdgeInsets.all(
                    math.max(0, (dimension - iconSize) / 2),
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(radius),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Desktop panels can scroll legacy wide forms. Mobile forms use [fitWidth] to
/// reflow fields vertically inside the visible panel.
class NodeEditorPanelViewport extends StatelessWidget {
  const NodeEditorPanelViewport({
    super.key,
    required this.child,
    this.fitWidth = false,
  });

  final Widget child;

  /// Mobile forms reflow inside the visible panel; desktop canvases can retain
  /// a horizontally scrollable minimum width for legacy dense editors.
  final bool fitWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => fitWidth
        ? SizedBox(
            width: constraints.maxWidth,
            height: constraints.maxHeight,
            child: child,
          )
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: math.max(
                320 *
                    math.max(
                      1.0,
                      MediaQuery.textScalerOf(context).scale(14) / 14,
                    ),
                constraints.maxWidth,
              ),
              height: constraints.maxHeight,
              child: child,
            ),
          ),
  );
}

/// A keyboard-safe mobile node picker. The header keeps its dismissal action
/// visible while all explanatory text, search controls and results scroll.
class NodeEditorMobileSheet extends StatelessWidget {
  const NodeEditorMobileSheet({
    super.key,
    required this.header,
    required this.child,
    required this.onDismiss,
  });

  final Widget header;
  final Widget child;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onDismiss,
    child: ColoredBox(
      color: Theme.of(context).colorScheme.scrim.withAlpha(96),
      child: SafeArea(
        minimum: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, constraints) => Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 420,
                maxHeight: constraints.maxHeight,
              ),
              child: GestureDetector(
                onTap: () {},
                child: GlassPanel.floating(
                  radius: AppDesignTokens.cardRadius,
                  padding: EdgeInsets.zero,
                  child: Material(
                    type: MaterialType.transparency,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                          child: header,
                        ),
                        Flexible(
                          child: ClipRRect(
                            borderRadius: const BorderRadius.vertical(
                              bottom: Radius.circular(
                                AppDesignTokens.cardRadius,
                              ),
                            ),
                            child: SingleChildScrollView(
                              key: const ValueKey('node-mobile-picker-scroll'),
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              padding: const EdgeInsets.all(12),
                              child: child,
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
      ),
    ),
  );
}

/// One floating material for an overlay above a reading panel. A normal nested
/// card inherits solid to avoid stacking lenses; a history drawer is a separate
/// composited layer and must sample the panel behind it instead.
class NodeEditorOverlaySurface extends StatelessWidget {
  const NodeEditorOverlaySurface({
    super.key,
    required this.child,
    this.radius = AppDesignTokens.cardRadius,
  });

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) => glass.InheritedGlassSurfaceStyle(
    surfaceStyle: glass.GlassSurfaceStyle.glass,
    child: GlassPanel.floating(
      radius: radius,
      padding: EdgeInsets.zero,
      child: child,
    ),
  );
}

/// A shallow control face, never another backdrop filter inside a panel.
Color nodeEditorControlColor(BuildContext context, {bool selected = false}) {
  final theme = Theme.of(context);
  final translucent =
      AppSurfaceTheme.of(context).isTranslucent &&
      !MediaQuery.highContrastOf(context) &&
      !glass.GlassAccessibilityData.of(context).reduceTransparency;
  return AppControlStyle.surface(
    theme.colorScheme,
    selected: selected,
    glass: translucent,
  );
}

/// A visible grip with mouse, touch, keyboard and accessibility adjustments.
class NodeEditorResizeHandle extends StatefulWidget {
  const NodeEditorResizeHandle({
    super.key,
    required this.axis,
    required this.label,
    required this.onDelta,
    this.onReset,
  });

  final Axis axis;
  final String label;
  final ValueChanged<double> onDelta;
  final VoidCallback? onReset;

  @override
  State<NodeEditorResizeHandle> createState() => _NodeEditorResizeHandleState();
}

class _NodeEditorResizeHandleState extends State<NodeEditorResizeHandle> {
  final FocusNode _focus = FocusNode();
  bool _hovered = false;
  bool _dragging = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final horizontal = widget.axis == Axis.horizontal;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: widget.label,
      onIncrease: () => widget.onDelta(24),
      onDecrease: () => widget.onDelta(-24),
      child: Focus(
        focusNode: _focus,
        onFocusChange: (_) => setState(() {}),
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final decrease = horizontal
              ? LogicalKeyboardKey.arrowLeft
              : LogicalKeyboardKey.arrowUp;
          final increase = horizontal
              ? LogicalKeyboardKey.arrowRight
              : LogicalKeyboardKey.arrowDown;
          if (event.logicalKey == decrease || event.logicalKey == increase) {
            widget.onDelta(event.logicalKey == decrease ? -16 : 16);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: MouseRegion(
          cursor: horizontal
              ? SystemMouseCursors.resizeColumn
              : SystemMouseCursors.resizeRow,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Tooltip(
            message: widget.label,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _focus.requestFocus,
              onDoubleTap: widget.onReset,
              onHorizontalDragStart: horizontal
                  ? (_) => setState(() => _dragging = true)
                  : null,
              onHorizontalDragUpdate: horizontal
                  ? (details) => widget.onDelta(details.delta.dx)
                  : null,
              onHorizontalDragEnd: horizontal
                  ? (_) => setState(() => _dragging = false)
                  : null,
              onHorizontalDragCancel: horizontal
                  ? () => setState(() => _dragging = false)
                  : null,
              onVerticalDragStart: !horizontal
                  ? (_) => setState(() => _dragging = true)
                  : null,
              onVerticalDragUpdate: !horizontal
                  ? (details) => widget.onDelta(details.delta.dy)
                  : null,
              onVerticalDragEnd: !horizontal
                  ? (_) => setState(() => _dragging = false)
                  : null,
              onVerticalDragCancel: !horizontal
                  ? () => setState(() => _dragging = false)
                  : null,
              child: Center(
                child: AnimatedContainer(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 140),
                  width: horizontal ? 4 : 40,
                  height: horizontal ? 40 : 4,
                  decoration: BoxDecoration(
                    color: (_hovered || _dragging || _focus.hasFocus)
                        ? scheme.primary
                        : scheme.outlineVariant.withAlpha(150),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A single floating glass surface keeps the rail light and follows the application's
/// liquid / blur / solid preferences without changing shared theme tokens.
class NodeEditorToolRail extends StatelessWidget {
  const NodeEditorToolRail({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: scheme.shadow.withAlpha(32),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: GlassPanel.floating(
        radius: 26,
        blur: 12,
        padding: const EdgeInsets.all(6),
        child: SingleChildScrollView(
          primary: false,
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }
}
