import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import '../utils/haptics.dart';
import 'tp_bottom_sheet.dart';
import 'tp_button.dart';
import 'tp_field_shell.dart';
import 'tp_ripple.dart';

/// Inline wheel picker supporting touch, mouse-drag and scroll-wheel
/// selection with a soft center highlight band and tactile selection haptics.
class TpWheelPicker<T> extends StatefulWidget {
  const TpWheelPicker({
    super.key,
    required this.items,
    required this.initialIndex,
    required this.labelBuilder,
    required this.onSelectedItemChanged,
    this.height = 216,
    this.itemExtent = 42,
  });

  final List<T> items;
  final int initialIndex;
  final String Function(T item) labelBuilder;
  final ValueChanged<int> onSelectedItemChanged;
  final double height;
  final double itemExtent;

  @override
  State<TpWheelPicker<T>> createState() => _TpWheelPickerState<T>();
}

class _TpWheelPickerState<T> extends State<TpWheelPicker<T>> {
  late int _selectedIndex = widget.items.isEmpty
      ? 0
      : widget.initialIndex.clamp(0, widget.items.length - 1);
  late final FixedExtentScrollController _controller =
      FixedExtentScrollController(initialItem: _selectedIndex);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return SizedBox(height: widget.height);
    final TpColors colors = context.tpColors;
    final ScrollBehavior behavior = ScrollConfiguration.of(context);

    return SizedBox(
      height: widget.height,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          IgnorePointer(
            child: Container(
              height: widget.itemExtent,
              decoration: BoxDecoration(
                color: colors.textPrimary.withValues(
                  alpha: colors.isDark ? 0.11 : 0.065,
                ),
                borderRadius: BorderRadius.circular(TpTokens.radiusS),
              ),
            ),
          ),
          ScrollConfiguration(
            behavior: behavior.copyWith(
              dragDevices: <PointerDeviceKind>{
                ...behavior.dragDevices,
                PointerDeviceKind.mouse,
              },
            ),
            child: ListWheelScrollView.useDelegate(
              controller: _controller,
              itemExtent: widget.itemExtent,
              diameterRatio: 1.5,
              perspective: 0.0025,
              squeeze: 1.05,
              physics: const FixedExtentScrollPhysics(),
              onSelectedItemChanged: (int index) {
                if (index == _selectedIndex) return;
                setState(() => _selectedIndex = index);
                unawaited(AppHaptics.play(AppHaptics.selection));
                widget.onSelectedItemChanged(index);
              },
              childDelegate: ListWheelChildBuilderDelegate(
                childCount: widget.items.length,
                builder: (BuildContext context, int index) {
                  final bool selected = index == _selectedIndex;
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: TpTokens.space3,
                      ),
                      child: Text(
                        widget.labelBuilder(widget.items[index]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: selected ? 17 : 15,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400,
                          color: selected
                              ? colors.textPrimary
                              : colors.textMuted,
                          fontFeatures: TpTypography.tabularFigures,
                          fontFamilyFallback: TpTypography.fontFamilyFallback,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Presents a [TpWheelPicker] inside a [TpBottomSheet] with explicit cancel /
/// confirm actions. Dismissing returns `null`; confirming returns the chosen
/// item.
Future<T?> showTpWheelPicker<T>({
  required BuildContext context,
  required String title,
  required List<T> items,
  required String Function(T item) labelBuilder,
  T? initialValue,
  String cancelLabel = '取消',
  String confirmLabel = '确定',
}) {
  if (items.isEmpty) return Future<T?>.value();
  int selectedIndex = initialValue == null
      ? 0
      : items.indexOf(initialValue).clamp(0, items.length - 1);

  return TpBottomSheet.show<T>(
    context: context,
    title: title,
    leadingAction: _SheetCancelAction(
      label: cancelLabel,
      onPressed: () => Navigator.of(context).pop(),
    ),
    trailingAction: TpButton(
      label: confirmLabel,
      variant: TpButtonVariant.text,
      size: TpButtonSize.small,
      onPressed: () => Navigator.of(context).pop(items[selectedIndex]),
    ),
    builder: (BuildContext sheetContext) => TpWheelPicker<T>(
      items: items,
      initialIndex: selectedIndex,
      labelBuilder: labelBuilder,
      onSelectedItemChanged: (int index) => selectedIndex = index,
    ),
  );
}

class _SheetCancelAction extends StatelessWidget {
  const _SheetCancelAction({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final TpColors colors = context.tpColors;
    return TpRipple(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(TpTokens.radiusS),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 34, minWidth: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: TpTokens.space2),
          child: Center(
            widthFactor: 1,
            child: Text(
              label,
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
    );
  }
}

/// Form field built on [TpFieldShell] that opens [showTpWheelPicker].
class TpWheelPickerField<T> extends StatelessWidget {
  const TpWheelPickerField({
    super.key,
    required this.items,
    required this.labelBuilder,
    required this.onChanged,
    this.value,
    this.label,
    this.sheetTitle,
    this.placeholder = '请选择',
    this.prefixIcon,
    this.enabled = true,
    this.semanticLabel,
  });

  final List<T> items;
  final String Function(T item) labelBuilder;
  final ValueChanged<T> onChanged;
  final T? value;
  final String? label;
  final String? sheetTitle;
  final String placeholder;
  final IconData? prefixIcon;
  final bool enabled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final String text =
        value == null ? placeholder : labelBuilder(value as T);
    return TpFieldShell(
      label: label,
      text: text,
      leadingIcon: prefixIcon,
      trailingIcon: TpIcons.expandMore,
      muted: value == null,
      enabled: enabled,
      semanticLabel: semanticLabel,
      onTap: (BuildContext fieldContext) => unawaited(_pick(fieldContext)),
    );
  }

  Future<void> _pick(BuildContext context) async {
    final T? picked = await showTpWheelPicker<T>(
      context: context,
      title: sheetTitle ?? label ?? placeholder,
      items: items,
      labelBuilder: labelBuilder,
      initialValue: value,
    );
    if (picked != null) onChanged(picked);
  }
}
