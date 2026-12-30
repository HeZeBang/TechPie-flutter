import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../components/tp_bottom_sheet.dart';
import '../components/tp_button.dart';
import '../components/tp_dialog.dart';
import '../components/tp_field_shell.dart';
import '../theme/theme.dart';
import '../utils/adaptive_layout.dart';
import '../utils/platform.dart';
import 'adaptive_checkbox.dart';
import 'adaptive_select.dart';
import 'schedule_picker_sheet.dart';

/// [AdaptiveSelect]'s multi-choice sibling: the same field, opening a list to
/// choose from (checkboxes on Android, trailing checkmarks on iOS). The choice
/// is applied on 确定, so 取消 means what it says.
class AdaptiveMultiSelect extends StatelessWidget {
  const AdaptiveMultiSelect({
    super.key,
    required this.options,
    required this.values,
    required this.onChanged,
    required this.summary,
    this.placeholder = '请选择',
    this.title,
    this.width,
    this.height = iosMinimumInteractiveDimension,
  });

  final List<AdaptiveSelectOption> options;
  final Set<String> values;
  final ValueChanged<Set<String>> onChanged;

  /// What the field reads while closed; the caller knows what is useful there.
  final String summary;

  final String placeholder;
  final String? title;
  final double? width;
  final double height;

  bool get _hasValues => values.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    if (!isIos()) return _buildMaterialField(context);

    final foreground = CupertinoColors.label.resolveFrom(context);
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);

    return _field(
      context,
      background: CupertinoColors.secondarySystemFill.resolveFrom(context),
      radius: 10,
      padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 10, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _hasValues ? summary : placeholder,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _hasValues ? foreground : secondary,
                fontSize: 15,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Icon(
            CupertinoIcons.chevron_up_chevron_down,
            size: 14,
            color: secondary,
          ),
        ],
      ),
    );
  }

  Widget _buildMaterialField(BuildContext context) {
    return TpFieldShell(
      text: _hasValues ? summary : placeholder,
      trailingIcon: TpIcons.expandMore,
      muted: !_hasValues,
      enabled: options.isNotEmpty,
      width: width,
      height: height,
      onTap: (BuildContext fieldContext) => unawaited(_showOptions(fieldContext)),
    );
  }

  Widget _field(
    BuildContext context, {
    required Color background,
    required double radius,
    required EdgeInsetsGeometry padding,
    required Widget child,
  }) {
    return SizedBox(
      width: width ?? double.infinity,
      height: height,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(radius),
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: options.isEmpty
              ? null
              : () => unawaited(_showOptions(context)),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }

  Future<void> _showOptions(BuildContext context) async {
    if (isIos()) return _showIosOptions(context);
    if (usesMacOsNativeControls() || usesSidebarLayout(context)) {
      return _showDesktopOptions(context);
    }
    final pending = {...values};

    final confirmed = await TpBottomSheet.show<Set<String>>(
      context: context,
      useRootNavigator: true,
      expandable: true,
      title: title ?? placeholder,
      leadingAction: TpButton(
        label: '取消',
        variant: TpButtonVariant.text,
        size: TpButtonSize.small,
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
      ),
      trailingAction: TpButton(
        label: '确定',
        variant: TpButtonVariant.text,
        size: TpButtonSize.small,
        onPressed: () =>
            Navigator.of(context, rootNavigator: true).pop({...pending}),
      ),
      scrollBuilder: (sheetContext, scrollController) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return ListView.builder(
              controller: scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                TpTokens.space4,
                TpTokens.space1,
                TpTokens.space4,
                TpBottomSheet.contentBottomPaddingOf(sheetContext),
              ),
              itemCount: options.length,
              itemBuilder: (context, index) {
                final option = options[index];
                final selected = pending.contains(option.value);
                return AdaptiveCheckboxRow(
                  title: option.label,
                  value: selected,
                  showDivider: index < options.length - 1,
                  onChanged: (checked) => setModalState(() {
                    if (checked ?? false) {
                      pending.add(option.value);
                    } else {
                      pending.remove(option.value);
                    }
                  }),
                );
              },
            );
          },
        );
      },
    );

    if (confirmed != null) onChanged(confirmed);
  }

  Future<void> _showDesktopOptions(BuildContext context) async {
    final pending = {...values};
    final confirmed = await TpDialog.show<Set<String>>(
      context: context,
      title: title ?? placeholder,
      maxWidth: 420,
      content: StatefulBuilder(
        builder: (context, setDialogState) {
          return ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: options.length,
              itemBuilder: (context, index) {
                final option = options[index];
                final selected = pending.contains(option.value);
                return AdaptiveCheckboxRow(
                  title: option.label,
                  value: selected,
                  showDivider: index < options.length - 1,
                  onChanged: (checked) => setDialogState(() {
                    if (checked ?? false) {
                      pending.add(option.value);
                    } else {
                      pending.remove(option.value);
                    }
                  }),
                );
              },
            ),
          );
        },
      ),
      actions: <TpDialogAction>[
        const TpDialogAction(label: '取消'),
        TpDialogAction(label: '确定', isDefault: true, result: pending),
      ],
    );
    if (confirmed != null) onChanged({...confirmed});
  }

  /// iOS: an inset-grouped list whose chosen rows carry a trailing ✓ — what
  /// Clock's Repeat and Reminders' custom repeat do — in the shared sheet.
  Future<void> _showIosOptions(BuildContext context) async {
    final pending = {...values};
    final confirmed = await showSchedulePickerSheet<Set<String>>(
      context: context,
      title: title ?? placeholder,
      selection: () => pending,
      grouped: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.7,
          ),
          child: SingleChildScrollView(
            child: CupertinoListSection.insetGrouped(
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              children: [
                for (final option in options)
                  Semantics(
                    selected: pending.contains(option.value),
                    child: CupertinoListTile(
                      title: Text(option.label),
                      trailing: pending.contains(option.value)
                          ? Icon(
                              CupertinoIcons.checkmark_alt,
                              color: Theme.of(context).colorScheme.primary,
                            )
                          : null,
                      onTap: () => setSheetState(() {
                        if (!pending.remove(option.value)) pending.add(option.value);
                      }),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (confirmed != null) onChanged(confirmed);
  }
}
