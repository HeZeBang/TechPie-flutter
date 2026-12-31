import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import 'tp_bottom_sheet.dart';
import 'tp_button.dart';
import 'tp_field_shell.dart';
import 'tp_ripple.dart';
import 'tp_wheel_picker.dart';

/// Shows a PieUI-themed single-date picker and returns the chosen date.
Future<DateTime?> showTpDatePicker({
  required BuildContext context,
  DateTime? initialDate,
  DateTime? firstDate,
  DateTime? lastDate,
  String? helpText,
  Locale? locale,
  bool useRootNavigator = true,
  TransitionBuilder? builder,
}) {
  final TpColors colors = context.tpColors;
  final DateTime now = DateTime.now();
  return showDatePicker(
    context: context,
    initialDate: initialDate ?? now,
    firstDate: firstDate ?? DateTime(now.year - 5),
    lastDate: lastDate ?? DateTime(now.year + 5),
    helpText: helpText,
    locale: locale,
    useRootNavigator: useRootNavigator,
    builder: (BuildContext context, Widget? child) {
      final Widget themed = Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(
            primary: colors.brand,
            surface: colors.surface,
          ),
          datePickerTheme: DatePickerThemeData(
            backgroundColor: colors.surface,
            headerBackgroundColor: colors.surfaceSubtle,
            headerForegroundColor: colors.textPrimary,
          ),
        ),
        child: child ?? const SizedBox.shrink(),
      );
      return builder != null ? builder(context, themed) : themed;
    },
  );
}

/// Shows a PieUI-themed date range picker and returns the chosen range.
Future<DateTimeRange?> showTpDateRangePicker({
  required BuildContext context,
  DateTimeRange? initialDateRange,
  DateTime? firstDate,
  DateTime? lastDate,
  String? helpText,
  String? saveText,
  bool useRootNavigator = true,
}) {
  final ThemeData hostTheme = Theme.of(context);
  final TpColors? explicitColors = hostTheme.extension<TpColors>();
  final TpColors colors = explicitColors ?? context.tpColors;
  final Color primary = explicitColors?.brand ?? hostTheme.colorScheme.primary;
  final SystemUiOverlayStyle overlayStyle = colors.isDark
      ? SystemUiOverlayStyle.light
      : SystemUiOverlayStyle.dark;
  final DateTime now = DateTime.now();
  return showDateRangePicker(
    context: context,
    initialDateRange: initialDateRange,
    firstDate: firstDate ?? DateTime(now.year - 5),
    lastDate: lastDate ?? DateTime(now.year + 5),
    helpText: helpText,
    saveText: saveText,
    useRootNavigator: useRootNavigator,
    builder: (BuildContext context, Widget? child) {
      final ThemeData currentTheme = Theme.of(context);
      return Theme(
        data: currentTheme.copyWith(
          colorScheme: currentTheme.colorScheme.copyWith(
            primary: primary,
            surface: colors.surface,
          ),
          appBarTheme: currentTheme.appBarTheme.copyWith(
            systemOverlayStyle: overlayStyle,
          ),
          datePickerTheme: DatePickerThemeData(
            backgroundColor: colors.surface,
            headerBackgroundColor: colors.surfaceSubtle,
            headerForegroundColor: colors.textPrimary,
            rangeSelectionBackgroundColor: primary.withValues(
              alpha: colors.isDark ? 0.24 : 0.14,
            ),
          ),
        ),
        child: child ?? const SizedBox.shrink(),
      );
    },
  );
}

/// Shows a PieUI-themed time picker and returns the chosen time.
Future<TimeOfDay?> showTpTimePicker({
  required BuildContext context,
  TimeOfDay? initialTime,
}) {
  final TpColors colors = context.tpColors;
  return showTimePicker(
    context: context,
    initialTime: initialTime ?? TimeOfDay.now(),
    builder: (BuildContext context, Widget? child) {
      return Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(
            primary: colors.brand,
            surface: colors.surface,
          ),
          timePickerTheme: TimePickerThemeData(
            backgroundColor: colors.surface,
            dialBackgroundColor: colors.surfaceSubtle,
            hourMinuteColor: colors.surfaceSubtle,
          ),
        ),
        child: child ?? const SizedBox.shrink(),
      );
    },
  );
}

/// Form field built on [TpFieldShell] that opens [showTpDatePicker].
class TpDatePickerField extends StatelessWidget {
  const TpDatePickerField({
    super.key,
    this.value,
    required this.onChanged,
    this.firstDate,
    this.lastDate,
    this.label,
    this.placeholder = '选择日期',
    this.enabled = true,
    this.semanticLabel,
  });

  final DateTime? value;
  final ValueChanged<DateTime> onChanged;
  final DateTime? firstDate;
  final DateTime? lastDate;
  final String? label;
  final String placeholder;
  final bool enabled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return TpFieldShell(
      label: label,
      text: value == null ? placeholder : formatDate(value!),
      leadingIcon: TpIcons.calendar,
      trailingIcon: TpIcons.chevronRight,
      muted: value == null,
      enabled: enabled,
      semanticLabel: semanticLabel,
      onTap: (BuildContext fieldContext) => unawaited(_pick(fieldContext)),
    );
  }

  Future<void> _pick(BuildContext context) async {
    final DateTime? picked = await showTpDatePicker(
      context: context,
      initialDate: value,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (picked != null) onChanged(picked);
  }

  static String formatDate(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}

/// Form field built on [TpFieldShell] that opens [showTpDateRangePicker].
class TpDateRangePickerField extends StatelessWidget {
  const TpDateRangePickerField({
    super.key,
    this.value,
    required this.onChanged,
    this.firstDate,
    this.lastDate,
    this.label,
    this.placeholder = '选择日期范围',
    this.enabled = true,
    this.semanticLabel,
  });

  final DateTimeRange? value;
  final ValueChanged<DateTimeRange> onChanged;
  final DateTime? firstDate;
  final DateTime? lastDate;
  final String? label;
  final String placeholder;
  final bool enabled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final String text = value == null
        ? placeholder
        : '${TpDatePickerField.formatDate(value!.start)} ~ ${TpDatePickerField.formatDate(value!.end)}';
    return TpFieldShell(
      label: label,
      text: text,
      leadingIcon: TpIcons.calendar,
      trailingIcon: TpIcons.chevronRight,
      muted: value == null,
      enabled: enabled,
      semanticLabel: semanticLabel,
      onTap: (BuildContext fieldContext) => unawaited(_pick(fieldContext)),
    );
  }

  Future<void> _pick(BuildContext context) async {
    final DateTimeRange? picked = await showTpDateRangePicker(
      context: context,
      initialDateRange: value,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (picked != null) onChanged(picked);
  }
}

/// Form field built on [TpFieldShell] that opens [showTpTimePicker].
class TpTimePickerField extends StatelessWidget {
  const TpTimePickerField({
    super.key,
    this.value,
    required this.onChanged,
    this.label,
    this.placeholder = '选择时间',
    this.enabled = true,
    this.semanticLabel,
  });

  final TimeOfDay? value;
  final ValueChanged<TimeOfDay> onChanged;
  final String? label;
  final String placeholder;
  final bool enabled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return TpFieldShell(
      label: label,
      text: value == null ? placeholder : formatTime(value!),
      leadingIcon: TpIcons.clock,
      trailingIcon: TpIcons.chevronRight,
      muted: value == null,
      enabled: enabled,
      semanticLabel: semanticLabel,
      onTap: (BuildContext fieldContext) => unawaited(_pick(fieldContext)),
    );
  }

  Future<void> _pick(BuildContext context) async {
    final TimeOfDay? picked = await showTpTimePicker(
      context: context,
      initialTime: value,
    );
    if (picked != null) onChanged(picked);
  }

  static String formatTime(TimeOfDay time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}

/// Year-month pair for billing, allowance and semester month pickers.
@immutable
class TpYearMonth {
  const TpYearMonth(this.year, this.month) : assert(month >= 1 && month <= 12);

  final int year;
  final int month;

  String format() => '$year-${month.toString().padLeft(2, '0')}';

  @override
  bool operator ==(Object other) =>
      other is TpYearMonth && other.year == year && other.month == month;

  @override
  int get hashCode => Object.hash(year, month);
}

/// Presents a dual-wheel year + month picker inside [TpBottomSheet].
Future<TpYearMonth?> showTpMonthYearPicker({
  required BuildContext context,
  String title = '选择年月',
  TpYearMonth? initialValue,
  int? minYear,
  int? maxYear,
  String cancelLabel = '取消',
  String confirmLabel = '确定',
}) {
  final DateTime now = DateTime.now();
  final int startYear = minYear ?? now.year - 5;
  final int endYear = maxYear ?? now.year + 2;
  final List<int> years = List<int>.generate(
    (endYear - startYear + 1).clamp(1, 200),
    (int i) => startYear + i,
  );
  const List<int> months = <int>[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];

  final TpYearMonth seed = initialValue ?? TpYearMonth(now.year, now.month);
  int year = seed.year.clamp(years.first, years.last);
  int month = seed.month.clamp(1, 12);

  final TpColors colors = context.tpColors;
  return TpBottomSheet.show<TpYearMonth>(
    context: context,
    title: title,
    leadingAction: TpRipple(
      onTap: () => Navigator.of(context).pop(),
      borderRadius: BorderRadius.circular(TpTokens.radiusS),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 34, minWidth: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: TpTokens.space2),
          child: Center(
            widthFactor: 1,
            child: Text(
              cancelLabel,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: colors.textSecondary,
                fontFamilyFallback: TpTypography.fontFamilyFallback,
              ),
            ),
          ),
        ),
      ),
    ),
    trailingAction: TpButton(
      label: confirmLabel,
      variant: TpButtonVariant.text,
      size: TpButtonSize.small,
      onPressed: () => Navigator.of(context).pop(TpYearMonth(year, month)),
    ),
    builder: (BuildContext sheetContext) {
      return Row(
        children: <Widget>[
          Expanded(
            child: TpWheelPicker<int>(
              items: years,
              initialIndex: years.indexOf(year),
              labelBuilder: (int y) => '$y 年',
              onSelectedItemChanged: (int i) => year = years[i],
            ),
          ),
          const SizedBox(width: TpTokens.space3),
          Expanded(
            child: TpWheelPicker<int>(
              items: months,
              initialIndex: month - 1,
              labelBuilder: (int m) => '$m 月',
              onSelectedItemChanged: (int i) => month = months[i],
            ),
          ),
        ],
      );
    },
  );
}

/// Form field built on [TpFieldShell] that opens [showTpMonthYearPicker].
class TpMonthYearPickerField extends StatelessWidget {
  const TpMonthYearPickerField({
    super.key,
    this.value,
    required this.onChanged,
    this.minYear,
    this.maxYear,
    this.label,
    this.placeholder = '选择年月',
    this.enabled = true,
    this.semanticLabel,
  });

  final TpYearMonth? value;
  final ValueChanged<TpYearMonth> onChanged;
  final int? minYear;
  final int? maxYear;
  final String? label;
  final String placeholder;
  final bool enabled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return TpFieldShell(
      label: label,
      text: value == null ? placeholder : value!.format(),
      leadingIcon: TpIcons.calendar,
      trailingIcon: TpIcons.chevronRight,
      muted: value == null,
      enabled: enabled,
      semanticLabel: semanticLabel,
      onTap: (BuildContext fieldContext) => unawaited(_pick(fieldContext)),
    );
  }

  Future<void> _pick(BuildContext context) async {
    final TpYearMonth? picked = await showTpMonthYearPicker(
      context: context,
      title: label ?? placeholder,
      initialValue: value,
      minYear: minYear,
      maxYear: maxYear,
    );
    if (picked != null) onChanged(picked);
  }
}
