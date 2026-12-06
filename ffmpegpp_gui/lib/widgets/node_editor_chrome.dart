import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_design_tokens.dart';
import 'glass_panel.dart';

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

/// Search remains a solid input well even beside a floating editor toolbar.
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
          fillColor: AppDesignTokens.input(scheme.brightness),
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
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool? selected;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeColor = color ?? scheme.primary;
    return Semantics(
      toggled: selected,
      child: IconButton(
        tooltip: label,
        onPressed: onPressed,
        icon: Icon(icon, size: 20),
        style: IconButton.styleFrom(
          foregroundColor: selected == true
              ? activeColor
              : scheme.onSurfaceVariant,
          backgroundColor: selected == true
              ? activeColor.withAlpha(24)
              : Colors.transparent,
          minimumSize: const Size.square(AppDesignTokens.minimumTouchTarget),
          maximumSize: const Size.square(AppDesignTokens.minimumTouchTarget),
          padding: const EdgeInsets.all(10),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppDesignTokens.controlRadius),
          ),
          side: selected == true
              ? BorderSide(color: activeColor.withAlpha(70))
              : BorderSide.none,
        ),
      ),
    );
  }
}

/// Narrow windows and large text can scroll wide parameter forms instead of
/// clipping their fields. Vertical scrolling remains each section's responsibility.
class NodeEditorPanelViewport extends StatelessWidget {
  const NodeEditorPanelViewport({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: math.max(
          320 * math.max(1.0, MediaQuery.textScalerOf(context).scale(14) / 14),
          constraints.maxWidth,
        ),
        height: constraints.maxHeight,
        child: child,
      ),
    ),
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
