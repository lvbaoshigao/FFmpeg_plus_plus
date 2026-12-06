import 'package:material_ui/material_ui.dart';

import '../theme/app_design_tokens.dart';

// Dense calendar and clock content needs an opaque, predictable text surface.
// Preserve the native locale, entry modes, keyboard paths and validation.
Widget _pickerSurface(BuildContext context, Widget child) {
  final theme = Theme.of(context);
  final highContrast = MediaQuery.highContrastOf(context);
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppDesignTokens.cardRadius),
    side: highContrast
        ? BorderSide(color: theme.colorScheme.onSurface, width: 1.5)
        : BorderSide.none,
  );
  final surface = AppDesignTokens.content(theme.brightness);
  return Theme(
    data: theme.copyWith(
      datePickerTheme: theme.datePickerTheme.copyWith(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        headerBackgroundColor: surface,
        headerForegroundColor: theme.colorScheme.onSurface,
        shape: shape,
      ),
      timePickerTheme: theme.timePickerTheme.copyWith(
        backgroundColor: surface,
        shape: shape,
      ),
    ),
    child: child,
  );
}

/// Date picker with the same defaults as [showDatePicker], plus the app's
/// reduced-motion route behavior.
Future<DateTime?> showAppDatePicker({
  required BuildContext context,
  DateTime? initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
}) {
  if (!MediaQuery.disableAnimationsOf(context)) {
    return showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      builder: (context, child) => _pickerSurface(context, child!),
    );
  }

  // showDatePicker applies the date-picker theme's locale outside its dialog.
  // Keep that behavior when constructing the zero-duration route ourselves.
  final locale = DatePickerTheme.of(context).locale;
  Widget dialog = DatePickerDialog(
    initialDate: initialDate,
    firstDate: firstDate,
    lastDate: lastDate,
  );
  if (locale != null) {
    dialog = Localizations.override(
      context: context,
      locale: locale,
      child: dialog,
    );
  }
  return showDialog<DateTime>(
    context: context,
    animationStyle: AnimationStyle.noAnimation,
    builder: (context) => _pickerSurface(context, dialog),
  );
}

/// Time picker with the same defaults as [showTimePicker], plus the app's
/// reduced-motion route behavior.
Future<TimeOfDay?> showAppTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  TimePickerEntryMode initialEntryMode = TimePickerEntryMode.dial,
}) {
  if (!MediaQuery.disableAnimationsOf(context)) {
    return showTimePicker(
      context: context,
      initialTime: initialTime,
      initialEntryMode: initialEntryMode,
      builder: (context, child) => _pickerSurface(context, child!),
    );
  }

  return showDialog<TimeOfDay>(
    context: context,
    animationStyle: AnimationStyle.noAnimation,
    builder: (context) => _pickerSurface(
      context,
      TimePickerDialog(
        initialTime: initialTime,
        initialEntryMode: initialEntryMode,
      ),
    ),
  );
}
