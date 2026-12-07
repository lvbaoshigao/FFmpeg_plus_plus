import 'package:flutter/widget_previews.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';

import '../theme/app_design_tokens.dart';

@Preview(
  name: 'Model search · neutral inline',
  group: 'AI settings',
  size: Size(320, 120),
  brightness: Brightness.light,
)
@Preview(
  name: 'Model search · dark large text',
  group: 'AI settings',
  size: Size(320, 160),
  brightness: Brightness.dark,
  textScaleFactor: 2,
)
Widget modelSearchFieldPreview() => const _ModelSearchFieldPreview();

class _ModelSearchFieldPreview extends StatefulWidget {
  const _ModelSearchFieldPreview();

  @override
  State<_ModelSearchFieldPreview> createState() =>
      _ModelSearchFieldPreviewState();
}

class _ModelSearchFieldPreviewState extends State<_ModelSearchFieldPreview> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    color: AppDesignTokens.page(Theme.brightnessOf(context)),
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(AppDesignTokens.spacing16),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AppDesignTokens.input(Theme.brightnessOf(context)),
            borderRadius: BorderRadius.circular(999),
          ),
          child: AppSearchField(
            controller: _controller,
            focusNode: _focus,
            hint: 'Search models',
            clearLabel: 'Clear search',
            inline: true,
            onChanged: (_) {},
            onClear: _controller.clear,
          ),
        ),
      ),
    ),
  );
}

/// Search inside an existing toolbar material, without a second opaque well.
/// This widget is platform independent so the production field can also run in
/// the web Widget Previewer without loading native settings services.
class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    this.fieldKey,
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.clearLabel,
    required this.onChanged,
    required this.onClear,
    this.inline = false,
  });

  final Key? fieldKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final String clearLabel;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  /// The containing toolbar already owns the search material.
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final opaque =
        MediaQuery.highContrastOf(context) ||
        glass.GlassAccessibilityData.of(context).reduceTransparency;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(19),
      borderSide: BorderSide(color: scheme.outlineVariant.withAlpha(70)),
    );
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => TextField(
        key: fieldKey,
        controller: controller,
        focusNode: focusNode,
        style: TextStyle(fontSize: 13, color: scheme.onSurface),
        textInputAction: TextInputAction.search,
        onTapOutside: (_) => focusNode.unfocus(),
        textAlignVertical: TextAlignVertical.center,
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          isDense: true,
          visualDensity: VisualDensity.standard,
          filled: !inline,
          fillColor: opaque
              ? AppDesignTokens.input(scheme.brightness)
              : scheme.onSurface.withValues(alpha: 0.045),
          constraints: const BoxConstraints(minHeight: 44),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          prefixIcon: Icon(
            Icons.search,
            size: 17,
            color: scheme.onSurfaceVariant,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 44,
            minHeight: 44,
          ),
          // InputDecorator otherwise reserves its own 48px suffix minimum,
          // even when the IconButton itself is explicitly 44px.
          suffixIconConstraints: const BoxConstraints(
            minWidth: 44,
            minHeight: 44,
          ),
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(
                  icon: Icon(
                    Icons.close,
                    size: 15,
                    color: scheme.onSurfaceVariant,
                  ),
                  tooltip: clearLabel,
                  onPressed: onClear,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  visualDensity: VisualDensity.standard,
                  style: IconButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    maximumSize: const Size(44, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
          border: inline ? InputBorder.none : border,
          enabledBorder: inline ? InputBorder.none : border,
          // The toolbar owns the material and outline for inline search. Keep
          // focus inside that same neutral well instead of adding an accent box.
          focusedBorder: inline
              ? InputBorder.none
              : border.copyWith(
                  borderSide: BorderSide(
                    color: scheme.onSurfaceVariant,
                    width: 1.5,
                  ),
                ),
        ),
      ),
    );
  }
}
