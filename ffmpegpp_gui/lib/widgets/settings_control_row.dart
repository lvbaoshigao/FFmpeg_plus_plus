import 'dart:math' as math;

import 'package:flutter/widget_previews.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/settings_typography.dart';
import 'app_icon.dart';

@Preview(
  name: 'Settings row · desktop',
  group: 'Settings',
  size: Size(840, 220),
  brightness: Brightness.light,
)
@Preview(
  name: 'Settings row · compact large text',
  group: 'Settings',
  size: Size(360, 480),
  brightness: Brightness.dark,
  textScaleFactor: 2,
)
Widget settingsControlRowPreview() => Material(
  child: SingleChildScrollView(
    padding: const EdgeInsets.all(20),
    child: SettingsControlRow(
      title: 'Card material',
      description: 'Choose how content cards appear, independently of the navigation theme.',
      control: OutlinedButton(
        onPressed: () {},
        child: const Text('Transparent liquid glass'),
      ),
    ),
  ),
);

/// A readable settings label beside a bounded desktop control.
/// Narrow containers and large text reflow without shrinking the text.
class SettingsControlRow extends StatelessWidget {
  const SettingsControlRow({
    super.key,
    required this.title,
    required this.control,
    this.description,
    this.icon,
    this.controlWidth = 280,
  });

  final String title;
  final String? description;
  final IconData? icon;
  final Widget control;
  final double controlWidth;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = controlWidth.clamp(240.0, 360.0);
        final labelMinimum = math.max(
          148.0,
          MediaQuery.textScalerOf(context).scale(13) * 9,
        );
        final label = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (icon != null) ...[
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: AppIcon(
                  icon,
                  size: 18,
                  applyTextScaling: false,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w500),
                  ),
                  if (description != null && description!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      description!,
                      style: SettingsTypography.description.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
        final inlineLayout = Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: label),
            const SizedBox(width: 24),
            SizedBox(width: width, child: control),
          ],
        );
        if (!constraints.hasBoundedWidth) {
          return SizedBox(
            width: labelMinimum + 24 + width,
            child: inlineLayout,
          );
        }
        if (constraints.maxWidth >= labelMinimum + 24 + width) {
          return inlineLayout;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            label,
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: SizedBox(
                width: math.min(width, constraints.maxWidth),
                child: control,
              ),
            ),
          ],
        );
      },
    );
  }
}
