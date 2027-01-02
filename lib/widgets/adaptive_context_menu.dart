import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/tp_popup_menu.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import 'macos/macos_native_controls.dart';

/// Entry in [showAdaptiveContextMenu].
@immutable
class AdaptiveContextMenuItem<T> {
  const AdaptiveContextMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.sfSymbol,
    this.enabled = true,
    this.checked,
    this.destructive = false,
  }) : isDivider = false;

  const AdaptiveContextMenuItem.divider()
      : value = null,
        label = '',
        icon = null,
        sfSymbol = null,
        enabled = false,
        checked = null,
        destructive = false,
        isDivider = true;

  final T? value;
  final String label;
  final IconData? icon;
  final String? sfSymbol;
  final bool enabled;
  final bool? checked;
  final bool destructive;
  final bool isDivider;
}

/// Presents a native `NSMenu` popup on macOS (falling back to PieUI
/// [showTpContextMenu] in unit tests where the platform channel is absent), and
/// a PieUI [showTpContextMenu] on other desktop/non-macOS platforms.
Future<T?> showAdaptiveContextMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<AdaptiveContextMenuItem<T>> items,
}) {
  if (usesMacOsNativeUiModals()) {
    return _showMacOsContextMenu<T>(
      context: context,
      globalPosition: globalPosition,
      items: items,
    );
  }
  return _showFlutterContextMenu<T>(
    context: context,
    globalPosition: globalPosition,
    items: items,
  );
}

Future<T?> _showMacOsContextMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<AdaptiveContextMenuItem<T>> items,
}) async {
  try {
    final index = await MacosNativeUi.showContextMenu(
      globalPosition: globalPosition,
      isDark: context.tpColors.isDark,
      items: [
        for (final item in items)
          item.isDivider
              ? const MacosPopUpItem.divider()
              : MacosPopUpItem(
                  label: item.label,
                  sfSymbol: item.sfSymbol,
                  enabled: item.enabled,
                  checked: item.checked ?? false,
                  isDestructive: item.destructive,
                ),
      ],
    );
    if (index == null || index < 0 || index >= items.length) return null;
    final picked = items[index];
    return picked.isDivider ? null : picked.value;
  } on MissingPluginException {
    if (!context.mounted) return null;
    return _showFlutterContextMenu<T>(
      context: context,
      globalPosition: globalPosition,
      items: items,
    );
  }
}

Future<T?> _showFlutterContextMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<AdaptiveContextMenuItem<T>> items,
}) async {
  T? picked;
  await showTpContextMenu(
    context: context,
    globalPosition: globalPosition,
    items: <TpPopupMenuItem>[
      for (final AdaptiveContextMenuItem<T> item in items)
        if (item.isDivider)
          const TpPopupMenuItem.gap()
        else
          TpPopupMenuItem(
            label: item.label,
            icon: item.icon,
            checked: item.checked,
            destructive: item.destructive,
            enabled: item.enabled,
            onTap: () => picked = item.value,
          ),
    ],
  );
  return picked;
}
