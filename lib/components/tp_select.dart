import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/tp_icons.dart';
import 'tp_field_shell.dart';
import 'tp_popup_menu.dart';

/// One option of a [TpSelect].
@immutable
class TpSelectOption<T> {
  const TpSelectOption({
    required this.value,
    required this.label,
    this.icon,
    this.subtitle,
    this.enabled = true,
  });

  final T value;
  final String label;
  final IconData? icon;
  final String? subtitle;
  final bool enabled;
}

/// Dropdown field built on [TpFieldShell] that opens the PieUI Liquid Glass
/// popup menu with a check on the active option.
class TpSelect<T> extends StatelessWidget {
  const TpSelect({
    super.key,
    required this.options,
    required this.onChanged,
    this.value,
    this.placeholder = '请选择',
    this.label,
    this.prefixIcon,
    this.enabled = true,
    this.width,
    this.height,
    this.shrinkWrap = false,
    this.semanticLabel,
  });

  final List<TpSelectOption<T>> options;
  final ValueChanged<T> onChanged;
  final T? value;
  final String placeholder;
  final String? label;
  final IconData? prefixIcon;
  final bool enabled;
  final double? width;
  final double? height;
  final bool shrinkWrap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final TpSelectOption<T>? current = _current();
    return TpFieldShell(
      label: label,
      text: current?.label ?? placeholder,
      leadingIcon: prefixIcon,
      trailingIcon: TpIcons.expandMore,
      muted: current == null,
      enabled: enabled,
      width: width,
      height: height,
      shrinkWrap: shrinkWrap,
      semanticLabel: semanticLabel,
      onTap: (BuildContext fieldContext) => unawaited(
        _open(fieldContext, current),
      ),
    );
  }

  TpSelectOption<T>? _current() {
    for (final TpSelectOption<T> option in options) {
      if (option.value == value) return option;
    }
    return null;
  }

  Future<void> _open(
    BuildContext fieldContext,
    TpSelectOption<T>? current,
  ) async {
    final RenderObject? box = fieldContext.findRenderObject();
    final Rect anchor = box is RenderBox
        ? box.localToGlobal(Offset.zero) & box.size
        : Rect.zero;
    await showTpPopupMenu(
      context: fieldContext,
      anchor: anchor,
      minWidth: anchor.width > 0 ? anchor.width : null,
      preferRight: true,
      items: <TpPopupMenuItem>[
        for (final TpSelectOption<T> option in options)
          TpPopupMenuItem(
            label: option.subtitle == null
                ? option.label
                : '${option.label} · ${option.subtitle}',
            icon: option.icon,
            selected: option.value == current?.value,
            enabled: option.enabled,
            onTap: () => onChanged(option.value),
          ),
      ],
    );
  }
}
