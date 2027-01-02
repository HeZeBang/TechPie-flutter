import 'package:flutter/material.dart';

import '../components/tp_popup_menu.dart';

class TgContextMenuItem {
  const TgContextMenuItem({
    required this.label,
    required this.onSelected,
    this.icon,
    this.checked,
    this.shortcutHint,
    this.isDestructive = false,
    this.enabled = true,
  }) : isDivider = false;

  const TgContextMenuItem.divider()
      : label = '',
        icon = null,
        checked = null,
        shortcutHint = null,
        isDestructive = false,
        enabled = false,
        isDivider = true,
        onSelected = _noop;

  static void _noop() {}

  final String label;
  final IconData? icon;
  final bool? checked;
  final String? shortcutHint;
  final bool isDestructive;
  final bool enabled;
  final bool isDivider;
  final VoidCallback onSelected;
}

/// Thin adapter forwarding directly to PieUI's [showTpContextMenu].
Future<void> showTgContextMenu({
  required BuildContext context,
  required Offset globalPosition,
  required List<TgContextMenuItem> items,
  double width = 216,
}) {
  if (items.isEmpty) return Future<void>.value();
  return showTpPopupMenu(
    context: context,
    anchor: Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
    minWidth: width,
    preferRight: true,
    items: <TpPopupMenuItem>[
      for (final TgContextMenuItem item in items)
        if (item.isDivider)
          const TpPopupMenuItem.gap()
        else
          TpPopupMenuItem(
            label: item.label,
            icon: item.icon,
            checked: item.checked,
            shortcutHint: item.shortcutHint,
            destructive: item.isDestructive,
            enabled: item.enabled,
            onTap: item.onSelected,
          ),
    ],
  );
}
