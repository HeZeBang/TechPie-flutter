import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/tp_colors.dart';
import '../theme/tp_icons.dart';
import '../theme/tp_tokens.dart';
import '../theme/tp_typography.dart';
import 'tp_checkbox.dart';
import 'tp_dialog.dart';
import 'tp_field_shell.dart';
import 'tp_ripple.dart';

/// One option of a [TpMultiSelect].
@immutable
class TpMultiSelectOption<T> {
  const TpMultiSelectOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.enabled = true,
  });

  final T value;
  final String label;
  final String? subtitle;
  final bool enabled;
}

/// Multi-value picker built on [TpFieldShell] that opens a Liquid Glass
/// [TpDialog] with checkbox rows.
class TpMultiSelect<T> extends StatelessWidget {
  const TpMultiSelect({
    super.key,
    required this.options,
    required this.values,
    required this.onChanged,
    this.placeholder = '请选择',
    this.label,
    this.enabled = true,
    this.semanticLabel,
  });

  final List<TpMultiSelectOption<T>> options;
  final Set<T> values;
  final ValueChanged<Set<T>> onChanged;
  final String placeholder;
  final String? label;
  final bool enabled;
  final String? semanticLabel;

  Iterable<TpMultiSelectOption<T>> get _selected =>
      options.where((TpMultiSelectOption<T> o) => values.contains(o.value));

  @override
  Widget build(BuildContext context) {
    final String summary = _selected
        .map((TpMultiSelectOption<T> o) => o.label)
        .join('、');

    return TpFieldShell(
      label: label,
      text: summary.isEmpty ? placeholder : summary,
      trailingMeta: '${values.length}/${options.length}',
      trailingIcon: TpIcons.chevronRight,
      muted: summary.isEmpty,
      enabled: enabled,
      semanticLabel: semanticLabel,
      onTap: (BuildContext fieldContext) => unawaited(_open(fieldContext)),
    );
  }

  Future<void> _open(BuildContext context) async {
    final Set<T> draft = <T>{...values};
    final Set<T>? result = await TpDialog.show<Set<T>>(
      context: context,
      title: label ?? '多选',
      content: StatefulBuilder(
        builder: (BuildContext context, StateSetter setState) {
          final TpColors colors = context.tpColors;
          return ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340, maxHeight: 320),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: options.length,
              itemBuilder: (BuildContext context, int index) {
                final TpMultiSelectOption<T> option = options[index];
                final bool selected = draft.contains(option.value);
                void toggle() {
                  setState(() {
                    if (selected) {
                      draft.remove(option.value);
                    } else {
                      draft.add(option.value);
                    }
                  });
                }

                return TpRipple(
                  onTap: option.enabled ? toggle : null,
                  pressedScale: 1,
                  rippleAlpha: 0.08,
                  borderRadius: BorderRadius.circular(TpTokens.radiusS),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: TpTokens.space1,
                      vertical: 6,
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                option.label,
                                style: TpTypography.itemTitle(colors).copyWith(
                                  color: option.enabled
                                      ? colors.textPrimary
                                      : colors.textMuted,
                                ),
                              ),
                              if (option.subtitle != null)
                                Text(
                                  option.subtitle!,
                                  style: TpTypography.itemMeta(colors),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: TpTokens.space3),
                        TpCheckbox(
                          value: selected,
                          enabled: option.enabled,
                          showHover: false,
                          onChanged: (bool value) => setState(() {
                            if (value) {
                              draft.add(option.value);
                            } else {
                              draft.remove(option.value);
                            }
                          }),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
      actions: <TpDialogAction>[
        const TpDialogAction(label: '取消', result: null),
        TpDialogAction(label: '完成', result: draft),
      ],
    );
    if (result != null) onChanged(result);
  }
}
