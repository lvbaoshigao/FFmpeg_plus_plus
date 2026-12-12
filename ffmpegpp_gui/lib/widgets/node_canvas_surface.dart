import 'package:material_ui/material_ui.dart';

/// An opaque node face, independent of the application's panel material.
///
/// Nodes share the canvas's background but always cover it. A simple fill and
/// border keep large graphs inexpensive to pan; no per-node glass/filter layer
/// or text shadow is needed.
class NodeCanvasSurface extends StatelessWidget {
  const NodeCanvasSurface({
    super.key,
    required this.defaultColor,
    required this.child,
    this.customColor,
    this.selected = false,
    this.width,
    this.height,
    this.radius = 10,
    this.padding = EdgeInsets.zero,
  });

  final Color defaultColor;

  /// User color or a plugin's declared display color. Preserve its RGB channels
  /// while making even legacy translucent colors fully opaque.
  final int? customColor;
  final Widget child;
  final bool selected;
  final double? width;
  final double? height;
  final double radius;
  final EdgeInsetsGeometry padding;

  static Color fillFor(Color defaultColor, {int? customColor}) =>
      (customColor == null ? defaultColor : Color(customColor)).withAlpha(255);

  /// Preserve a theme foreground when it is readable on this particular node.
  /// Custom/plugin colors can be much lighter or darker than the app theme.
  static Color foregroundFor(
    Color fill,
    Color preferred, {
    double minimumContrast = 4.5,
  }) {
    double contrast(Color foreground) {
      final a = fill.computeLuminance();
      final b = foreground.computeLuminance();
      return a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
    }

    final opaque = preferred.withAlpha(255);
    if (contrast(opaque) >= minimumContrast) return opaque;
    return contrast(Colors.black) >= contrast(Colors.white)
        ? Colors.black
        : Colors.white;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = fillFor(defaultColor, customColor: customColor);
    final foreground = foregroundFor(fill, scheme.onSurface);
    final highContrast = MediaQuery.highContrastOf(context);
    final border = selected
        ? foregroundFor(fill, scheme.primary, minimumContrast: 3)
        : highContrast
        ? foreground
        : Color.alphaBlend(foreground.withAlpha(92), fill);
    return Container(
      width: width,
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: border, width: selected ? 2 : 1),
        boxShadow: [
          BoxShadow(
            color: scheme.shadow.withAlpha(30),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: foreground),
        child: IconTheme.merge(
          data: IconThemeData(color: foreground),
          child: child,
        ),
      ),
    );
  }
}
